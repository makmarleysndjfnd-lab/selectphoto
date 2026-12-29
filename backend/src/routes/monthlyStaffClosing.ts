import { Router, Response } from 'express';
import { prisma } from '../services/prisma';
import { authenticateToken, AuthRequest } from '../middleware/authMiddleware';
import { getCompanyOperationalConfig } from '../services/companyOperationalConfigService';
import {
  closeEmployeeMonthlyCycle,
  computeEmployeeMonthlyPreview,
  createMonthlyClosingAdjustment,
  resolveMonthlyCycleBounds,
  signMonthlyClosingAdjustment,
  VALID_BONUS_CATEGORIES,
  VALID_DEDUCTION_CATEGORIES,
} from '../services/monthlyStaffClosingService';
import {
  formatBrlFromCents,
  getStoredFinancialPdfBinary,
  listStoredFinancialPdfs,
} from '../services/financialPdfArchiveService';
import { createDebitAdvance, normalizeProfileRole } from '../services/staffAdvanceService';

const router = Router();
router.use(authenticateToken);

const ADMIN_ROLES = ['ADMIN', 'SUPER_ADMIN', 'COMPANY_ADMIN', 'SUPERVISOR', 'OWNER'];
function isAdmin(role?: string): boolean {
  return ADMIN_ROLES.includes(String(role || '').toUpperCase());
}

function parseCentsFromBody(body: any, centsField = 'amountCents', brlField = 'amount'): number {
  if (body?.[centsField] !== undefined && body?.[centsField] !== null) {
    const n = Number(body[centsField]);
    return Number.isFinite(n) ? Math.round(n) : 0;
  }
  if (body?.[brlField] !== undefined && body?.[brlField] !== null) {
    const n = Number(String(body[brlField]).replace(',', '.'));
    return Number.isFinite(n) ? Math.round(n * 100) : 0;
  }
  return 0;
}

// ============================================================================
// 1. FECHAMENTO MENSAL — VISÃO ADMIN (TODOS OS FUNCIONÁRIOS) & EXTRATO PRÓPRIO
// ============================================================================

// GET /api/monthly-closing/overview?cycleKey=...&role=ALL|SELLER|PHOTOGRAPHER|SUPERVISOR
router.get('/overview', async (req: AuthRequest, res: Response) => {
  try {
    if (!isAdmin(req.user?.role)) {
      return res.status(403).json({ error: 'Acesso restrito à administração.' });
    }
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Empresa não identificada.' });

    const opCfg = await getCompanyOperationalConfig(companyId);
    const cycleKeyParam = typeof req.query.cycleKey === 'string' ? req.query.cycleKey.trim() : null;
    const roleFilter = String(req.query.role || 'ALL').trim().toUpperCase();
    const cycle = resolveMonthlyCycleBounds(opCfg.closingCycleDay, { cycleKey: cycleKeyParam });

    const users = await prisma.user.findMany({
      where: {
        companyId,
        active: true,
        role: { notIn: ['SUPER_ADMIN'] },
      },
      select: { id: true, name: true, role: true },
      orderBy: { name: 'asc' },
    });

    const filteredUsers =
      roleFilter === 'ALL'
        ? users
        : users.filter((u) => {
            const norm = normalizeProfileRole(u.role);
            if (roleFilter === 'SELLER') return norm === 'SELLER';
            if (roleFilter === 'PHOTOGRAPHER') return norm === 'PHOTOGRAPHER';
            if (roleFilter === 'SUPERVISOR' || roleFilter === 'STAFF') return norm === 'STAFF';
            return String(u.role).toUpperCase() === roleFilter;
          });

    const employees = [];
    for (const u of filteredUsers) {
      const preview = await computeEmployeeMonthlyPreview({
        companyId,
        userId: u.id,
        cycle,
        opCfg,
      });
      employees.push(preview);
    }

    const totals = employees.reduce(
      (acc, e) => {
        acc.totalSalesCents += e.totalSalesCents;
        acc.grossCommissionCents += e.grossCommissionCents;
        acc.openAdvancesCents += e.openAdvancesCents;
        acc.signedDeductionsCents += e.signedDeductionsCents;
        acc.estimatedNetPayoutCents += e.estimatedNetPayoutCents;
        acc.estimatedCarryoverDebtCents += e.estimatedCarryoverDebtCents;
        if (e.isClosed) acc.closedCount += 1;
        return acc;
      },
      {
        totalSalesCents: 0,
        grossCommissionCents: 0,
        openAdvancesCents: 0,
        signedDeductionsCents: 0,
        estimatedNetPayoutCents: 0,
        estimatedCarryoverDebtCents: 0,
        closedCount: 0,
      }
    );

    return res.json({
      closingMode: opCfg.closingMode,
      closingCycleDay: opCfg.closingCycleDay,
      enableBaseSalaryField: opCfg.enableBaseSalaryField,
      cycle,
      totals,
      employees,
    });
  } catch (error: any) {
    console.error('[MonthlyClosing] Erro ao carregar overview:', error);
    return res.status(500).json({ error: error.message || 'Erro ao carregar fechamento mensal.' });
  }
});

// GET /api/monthly-closing/my-extract?cycleKey=...
router.get('/my-extract', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const userId = req.user?.id;
    if (!companyId || !userId) return res.status(403).json({ error: 'Sessão inválida.' });

    const opCfg = await getCompanyOperationalConfig(companyId);
    if (!isAdmin(req.user?.role) && !opCfg.showMonthlyExtractToStaff) {
      return res.status(403).json({
        code: 'MONTHLY_EXTRACT_HIDDEN',
        error: 'A visualização do extrato mensal para funcionários está desabilitada nesta empresa.',
      });
    }

    const cycleKeyParam = typeof req.query.cycleKey === 'string' ? req.query.cycleKey.trim() : null;
    const cycle = resolveMonthlyCycleBounds(opCfg.closingCycleDay, { cycleKey: cycleKeyParam });
    const preview = await computeEmployeeMonthlyPreview({
      companyId,
      userId,
      cycle,
      opCfg,
    });

    return res.json({
      readOnly: true,
      closingMode: opCfg.closingMode,
      closingCycleDay: opCfg.closingCycleDay,
      ...preview,
    });
  } catch (error: any) {
    return res.status(error?.status || 500).json({ error: error.message || 'Erro ao carregar extrato mensal.' });
  }
});

// POST /api/monthly-closing/close — Encerrar e consolidar ciclo mensal do funcionário (Admin)
router.post('/close', async (req: AuthRequest, res: Response) => {
  try {
    if (!isAdmin(req.user?.role)) {
      return res.status(403).json({ error: 'Apenas administradores podem fechar o ciclo mensal.' });
    }
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Empresa não identificada.' });

    const userId = String(req.body?.userId || '').trim();
    if (!userId) return res.status(400).json({ error: 'userId é obrigatório.' });

    const cycleKey = typeof req.body?.cycleKey === 'string' ? req.body.cycleKey.trim() : null;
    const rawIdem = req.body?.idempotencyKey || req.headers['x-idempotency-key'];
    const idempotencyKey =
      typeof rawIdem === 'string' && rawIdem.trim().length > 0 ? rawIdem.trim().slice(0, 128) : null;

    const actor = await prisma.user.findUnique({ where: { id: req.user!.id }, select: { name: true } });
    const result = await closeEmployeeMonthlyCycle({
      companyId,
      userId,
      cycleKey,
      notes: typeof req.body?.notes === 'string' ? req.body.notes : null,
      paymentNote: typeof req.body?.paymentNote === 'string' ? req.body.paymentNote : null,
      idempotencyKey,
      actorUserId: req.user!.id,
      actorName: actor?.name || 'Administrador',
      ipAddress: (req.ip || null) as string | null,
    });

    return res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (error: any) {
    if (error?.status) {
      return res.status(error.status).json({
        error: error.message,
        ...(error.code ? { code: error.code } : {}),
      });
    }
    console.error('[MonthlyClosing] Erro ao fechar ciclo:', error);
    return res.status(500).json({ error: error.message || 'Erro ao encerrar ciclo mensal.' });
  }
});

// ============================================================================
// 2. DESCONTOS EXTRAS (EX.: MULTA DE TRÂNSITO) E BÔNUS NO ACERTO + ASSINATURA
// ============================================================================

// POST /api/monthly-closing/adjustments — Admin lança Multa/Desconto Extra ou Bônus
router.post('/adjustments', async (req: AuthRequest, res: Response) => {
  try {
    if (!isAdmin(req.user?.role)) {
      return res.status(403).json({ error: 'Apenas administradores podem lançar ajustes/multas no acerto.' });
    }
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Empresa não identificada.' });

    const userId = String(req.body?.userId || '').trim();
    const type = String(req.body?.type || 'DEDUCTION').trim().toUpperCase();
    const category = String(req.body?.category || (type === 'BONUS' ? 'OTHER_BONUS' : 'TRAFFIC_FINE'))
      .trim()
      .toUpperCase();
    const description = String(req.body?.description || '').trim();
    const amountCents = parseCentsFromBody(req.body);

    if (!userId) return res.status(400).json({ error: 'userId é obrigatório.' });
    if (type !== 'DEDUCTION' && type !== 'BONUS') {
      return res.status(400).json({ error: 'type deve ser DEDUCTION ou BONUS.' });
    }
    if (
      (type === 'DEDUCTION' && !(VALID_DEDUCTION_CATEGORIES as readonly string[]).includes(category)) ||
      (type === 'BONUS' && !(VALID_BONUS_CATEGORIES as readonly string[]).includes(category))
    ) {
      return res.status(400).json({ error: `Categoria inválida para ${type}: ${category}` });
    }
    if (description.length < 3) {
      return res.status(400).json({ error: 'Informe uma descrição clara da ocorrência/ajuste (mín. 3 caracteres).' });
    }
    if (amountCents <= 0) {
      return res.status(400).json({ error: 'Valor deve ser maior que zero.' });
    }

    const opCfg = await getCompanyOperationalConfig(companyId);
    const cycle = resolveMonthlyCycleBounds(opCfg.closingCycleDay, {
      cycleKey: typeof req.body?.cycleKey === 'string' ? req.body.cycleKey.trim() : null,
    });
    const occurrenceDate = req.body?.occurrenceDate ? new Date(req.body.occurrenceDate) : new Date();
    const actor = await prisma.user.findUnique({ where: { id: req.user!.id }, select: { name: true } });

    const adj = await createMonthlyClosingAdjustment({
      companyId,
      userId,
      cycleKey: cycle.cycleKey,
      type: type as 'DEDUCTION' | 'BONUS',
      category,
      description,
      occurrenceDate: isNaN(occurrenceDate.getTime()) ? new Date() : occurrenceDate,
      amountCents,
      attachmentUrl: typeof req.body?.attachmentUrl === 'string' ? req.body.attachmentUrl : null,
      signatureBase64: typeof req.body?.signatureBase64 === 'string' ? req.body.signatureBase64 : null,
      signedIp: (req.ip || null) as string | null,
      createdById: req.user!.id,
      createdByName: actor?.name || 'Administrador',
    });

    return res.status(201).json({ adjustment: adj });
  } catch (error: any) {
    if (error?.status) return res.status(error.status).json({ error: error.message });
    return res.status(500).json({ error: error.message || 'Erro ao lançar ocorrência/ajuste.' });
  }
});

// POST /api/monthly-closing/adjustments/:id/sign — Funcionário (ou Admin presencial) assina Multa/Desconto Extra
router.post('/adjustments/:id/sign', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId || !req.user?.id) return res.status(403).json({ error: 'Sessão inválida.' });

    const updated = await signMonthlyClosingAdjustment({
      companyId,
      adjustmentId: String(req.params.id || '').trim(),
      signerUserId: req.user.id,
      signerRole: req.user.role || 'SELLER',
      signatureBase64: String(req.body?.signatureBase64 || ''),
      signedIp: (req.ip || null) as string | null,
    });

    return res.json({ adjustment: updated });
  } catch (error: any) {
    if (error?.status) return res.status(error.status).json({ error: error.message });
    return res.status(500).json({ error: error.message || 'Erro ao assinar ocorrência.' });
  }
});

// GET /api/monthly-closing/pending-signatures — Todas as pendências de assinatura do funcionário (Vales + Multas)
router.get('/pending-signatures', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const userId = req.user?.id;
    if (!companyId || !userId) return res.status(403).json({ error: 'Sessão inválida.' });

    const [pendingAdvances, pendingAdjustments] = await Promise.all([
      prisma.staffAdvanceEntry.findMany({
        where: {
          companyId,
          userId,
          status: 'PENDING_STAFF_SIGNATURE',
        },
        orderBy: { createdAt: 'desc' },
      }),
      prisma.monthlyClosingAdjustment.findMany({
        where: {
          companyId,
          userId,
          status: 'PENDING_STAFF_SIGNATURE',
        },
        orderBy: { createdAt: 'desc' },
      }),
    ]);

    return res.json({
      totalPending: pendingAdvances.length + pendingAdjustments.length,
      pendingAdvances,
      pendingAdjustments,
    });
  } catch (error: any) {
    return res.status(500).json({ error: error.message || 'Erro ao consultar pendências de assinatura.' });
  }
});

// DELETE /api/monthly-closing/adjustments/:id — Admin cancela ajuste não fechado
router.delete('/adjustments/:id', async (req: AuthRequest, res: Response) => {
  try {
    if (!isAdmin(req.user?.role)) {
      return res.status(403).json({ error: 'Apenas administradores podem cancelar ajustes.' });
    }
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Empresa não identificada.' });

    const existing = await prisma.monthlyClosingAdjustment.findFirst({
      where: { id: String(req.params.id || ''), companyId },
    });
    if (!existing) return res.status(404).json({ error: 'Ajuste não encontrado.' });
    if (existing.monthlyStaffClosingId) {
      return res.status(409).json({ error: 'Ajuste já vinculado a um fechamento mensal consolidado.' });
    }

    const updated = await prisma.monthlyClosingAdjustment.update({
      where: { id: existing.id },
      data: { status: 'CANCELLED' },
    });
    return res.json({ cancelled: true, adjustment: updated });
  } catch (error: any) {
    return res.status(500).json({ error: error.message || 'Erro ao cancelar ajuste.' });
  }
});

// ============================================================================
// 3. REPASSE DIÁRIO DE ESPÉCIE (100% DINHEIRO VIVO) + CONVERSÃO EM VALE
// ============================================================================

router.post('/cash-repasse', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId || !req.user?.id) return res.status(403).json({ error: 'Sessão inválida.' });

    const targetSellerId =
      isAdmin(req.user.role) && typeof req.body?.sellerId === 'string' && req.body.sellerId.trim()
        ? req.body.sellerId.trim()
        : req.user.id;

    const referenceDate = String(req.body?.referenceDate || new Date().toISOString().slice(0, 10)).slice(0, 10);
    const expectedCashCents = parseCentsFromBody(req.body, 'expectedCashCents', 'expectedCash');
    const transferredCents = parseCentsFromBody(req.body, 'transferredCents', 'transferred');
    const retainedAsAdvanceCents = Math.max(
      0,
      req.body?.retainedAsAdvanceCents !== undefined
        ? Math.round(Number(req.body.retainedAsAdvanceCents))
        : Math.max(0, expectedCashCents - transferredCents)
    );
    const receiptUrl = typeof req.body?.receiptUrl === 'string' && req.body.receiptUrl.trim()
      ? req.body.receiptUrl.trim()
      : null;
    const signatureBase64 = typeof req.body?.signatureBase64 === 'string' && req.body.signatureBase64.trim()
      ? req.body.signatureBase64.trim()
      : null;
    const notes = typeof req.body?.notes === 'string' ? req.body.notes.trim() : null;

    if (transferredCents <= 0 && retainedAsAdvanceCents <= 0) {
      return res.status(400).json({ error: 'Informe o valor depositado/repassado ou o valor convertido em vale.' });
    }

    const actor = await prisma.user.findUnique({ where: { id: req.user.id }, select: { name: true } });
    const autoApprove = isAdmin(req.user.role);

    const txResult = await prisma.$transaction(async (tx) => {
      let advanceEntryId: string | null = null;
      if (retainedAsAdvanceCents > 0) {
        const advRes = await createDebitAdvance({
          companyId,
          userId: targetSellerId,
          profileRole: 'SELLER',
          category: 'CASH_DRAWER_WITHDRAWAL',
          amountCents: retainedAsAdvanceCents,
          status: autoApprove ? 'APPROVED' : 'PENDING_ADMIN_APPROVAL',
          originMode: autoApprove ? 'CASH_REPASSE_CONVERSION' : 'STAFF_REQUEST',
          notes:
            notes ||
            `Retenção de dinheiro em espécie do dia ${referenceDate} (Repassado ${formatBrlFromCents(
              transferredCents
            )} / Retido como Vale ${formatBrlFromCents(retainedAsAdvanceCents)})`,
          signatureBase64,
          signedIp: (req.ip || null) as string | null,
          createdById: req.user!.id,
          createdByName: actor?.name || 'Usuário',
          tx,
        });
        advanceEntryId = advRes.entry.id;
      }

      const proof = await tx.dailyCashRepasseProof.create({
        data: {
          companyId,
          sellerId: targetSellerId,
          referenceDate,
          expectedCashCents: Math.max(expectedCashCents, transferredCents + retainedAsAdvanceCents),
          transferredCents,
          retainedAsAdvanceCents,
          receiptUrl,
          notes,
          status: autoApprove ? 'APPROVED' : 'PENDING_REVIEW',
          reviewedByUserId: autoApprove ? req.user!.id : null,
          reviewedByName: autoApprove ? actor?.name || 'Administrador' : null,
          reviewedAt: autoApprove ? new Date() : null,
          advanceEntryId,
        },
      });

      return { proof, advanceEntryId };
    });

    return res.status(201).json(txResult);
  } catch (error: any) {
    return res.status(error?.status || 500).json({ error: error.message || 'Erro ao registrar repasse de espécie.' });
  }
});

router.post('/cash-repasse/:id/review', async (req: AuthRequest, res: Response) => {
  try {
    if (!isAdmin(req.user?.role)) {
      return res.status(403).json({ error: 'Apenas administradores podem aprovar/recusar repasses.' });
    }
    const companyId = req.user?.companyId;
    if (!companyId) return res.status(403).json({ error: 'Empresa não identificada.' });

    const decision = String(req.body?.decision || '').trim().toUpperCase();
    if (!['APPROVED', 'REJECTED'].includes(decision)) {
      return res.status(400).json({ error: 'decision deve ser APPROVED ou REJECTED.' });
    }

    const existing = await prisma.dailyCashRepasseProof.findFirst({
      where: { id: String(req.params.id || ''), companyId },
    });
    if (!existing) return res.status(404).json({ error: 'Comprovante de repasse não encontrado.' });

    const actor = await prisma.user.findUnique({ where: { id: req.user!.id }, select: { name: true } });
    const updated = await prisma.dailyCashRepasseProof.update({
      where: { id: existing.id },
      data: {
        status: decision,
        reviewedByUserId: req.user!.id,
        reviewedByName: actor?.name || 'Administrador',
        reviewedAt: new Date(),
        rejectionReason:
          decision === 'REJECTED' ? String(req.body?.reason || 'Comprovante rejeitado').trim() : null,
      },
    });
    return res.json({ proof: updated });
  } catch (error: any) {
    return res.status(500).json({ error: error.message || 'Erro ao revisar repasse.' });
  }
});

// ============================================================================
// 4. COFRE DE PDFs (RETENÇÃO 365 DIAS + CONSULTA COM FILTRO POR DATA)
// ============================================================================

// GET /api/monthly-closing/pdfs?startDate=YYYY-MM-DD&endDate=YYYY-MM-DD&userId=...&documentType=...
router.get('/pdfs', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const requesterId = req.user?.id;
    if (!companyId || !requesterId) return res.status(403).json({ error: 'Sessão inválida.' });

    const admin = isAdmin(req.user?.role);
    const requestedUserId =
      admin && typeof req.query.userId === 'string' && req.query.userId.trim()
        ? req.query.userId.trim()
        : admin
          ? null
          : requesterId;

    const documentType =
      typeof req.query.documentType === 'string' && req.query.documentType.trim() && req.query.documentType !== 'ALL'
        ? req.query.documentType.trim().toUpperCase()
        : null;

    let startDate: Date | null = null;
    if (typeof req.query.startDate === 'string' && req.query.startDate.trim()) {
      const s = req.query.startDate.trim();
      startDate = /^\d{4}-\d{2}-\d{2}$/.test(s)
        ? new Date(`${s}T00:00:00.000-03:00`)
        : new Date(s);
      if (isNaN(startDate.getTime())) startDate = null;
    }

    let endDate: Date | null = null;
    if (typeof req.query.endDate === 'string' && req.query.endDate.trim()) {
      const e = req.query.endDate.trim();
      endDate = /^\d{4}-\d{2}-\d{2}$/.test(e)
        ? new Date(`${e}T23:59:59.999-03:00`)
        : new Date(e);
      if (isNaN(endDate.getTime())) endDate = null;
    }

    const items = await listStoredFinancialPdfs({
      companyId,
      userId: requestedUserId,
      documentType,
      startDate,
      endDate,
      limit: req.query.limit ? Number(req.query.limit) : 100,
    });

    return res.json({
      retentionDays: 365,
      total: items.length,
      documents: items,
    });
  } catch (error: any) {
    return res.status(500).json({ error: error.message || 'Erro ao consultar arquivo de PDFs.' });
  }
});

// GET /api/monthly-closing/pdfs/:id/download — Stream do PDF real (application/pdf)
router.get('/pdfs/:id/download', async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const requesterId = req.user?.id;
    if (!companyId || !requesterId) return res.status(403).json({ error: 'Sessão inválida.' });

    const { doc, buffer } = await getStoredFinancialPdfBinary({
      companyId,
      pdfId: String(req.params.id || '').trim(),
      requesterUserId: requesterId,
      requesterRole: req.user?.role || 'SELLER',
    });

    const safeFileName = `${doc.documentType.toLowerCase()}-${doc.id.slice(0, 8)}.pdf`;
    res.setHeader('Content-Type', 'application/pdf');
    res.setHeader('Content-Disposition', `inline; filename="${safeFileName}"`);
    res.setHeader('Content-Length', String(buffer.length));
    res.setHeader('X-PDF-SHA256', doc.sha256 || '');
    return res.send(buffer);
  } catch (error: any) {
    if (error?.status) return res.status(error.status).json({ error: error.message });
    return res.status(500).json({ error: error.message || 'Erro ao baixar PDF.' });
  }
});

export default router;
