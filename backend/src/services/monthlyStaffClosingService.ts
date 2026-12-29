import crypto from 'crypto';
import { Prisma } from '@prisma/client';
import { prisma } from './prisma';
import { getCompanyOperationalConfig } from './companyOperationalConfigService';
import {
  resolveHistoricalSaleCommissionRate,
  resolvePhotographerCommission,
} from '../utils/commission';
import { getSaleEffectivePayments, getSaleNetValue, isSaleCancelled } from '../utils/saleNetHelper';
import { buildConfirmedSaleWhere } from '../utils/confirmedSaleFilter';
import {
  computeUserAdvanceSummary,
  createDebitAdvance,
  getCompanyAdvanceConfig,
  isAdvanceEntryCountingInBalance,
  normalizeProfileRole,
  settleAdvance,
} from './staffAdvanceService';
import {
  archiveFinancialPdf,
  formatBrlFromCents,
} from './financialPdfArchiveService';
import { recordOperationalAuditEvent } from './operationalAuditService';

const SAO_PAULO_OFFSET_MS = -3 * 60 * 60 * 1000;

export const ADJUSTMENT_CATEGORY_LABELS_PT: Record<string, string> = {
  TRAFFIC_FINE: 'Multa de Transito',
  VEHICLE_DAMAGE: 'Avaria de Veiculo / Equipamento',
  MATERIAL_LOSS: 'Perda / Extravio de Material',
  ABSENCE: 'Falta / Atraso',
  OTHER_DEDUCTION: 'Outro Desconto',
  GOAL_BONUS: 'Premiacao / Bonus de Meta',
  ALLOWANCE: 'Ajuda de Custo / Reembolso',
  OTHER_BONUS: 'Outro Acrescimo',
};

export const VALID_DEDUCTION_CATEGORIES = [
  'TRAFFIC_FINE',
  'VEHICLE_DAMAGE',
  'MATERIAL_LOSS',
  'ABSENCE',
  'OTHER_DEDUCTION',
] as const;

export const VALID_BONUS_CATEGORIES = [
  'GOAL_BONUS',
  'ALLOWANCE',
  'OTHER_BONUS',
] as const;

function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

function daysInMonth(year: number, month1Based: number): number {
  return new Date(Date.UTC(year, month1Based, 0)).getUTCDate();
}

export interface MonthlyCycleBounds {
  cycleKey: string;
  labelPtBr: string;
  closingCycleDay: number;
  startDate: Date;
  endDate: Date;
  startYmd: string;
  endYmd: string;
}

/**
 * Calcula início e fim exatos em BRT (-03:00) do ciclo mensal editável.
 * - closingCycleDay == 1 ou 0: mês calendário (01/MM 00:00 até últimoDia/MM 23:59:59.999)
 * - closingCycleDay in 2..28 (ex.: 10): 10/Mês A 00:00 até 09/Mês B 23:59:59.999
 */
export function resolveMonthlyCycleBounds(
  closingCycleDayRaw: number,
  options?: { cycleKey?: string | null; referenceDate?: Date }
): MonthlyCycleBounds {
  const closingCycleDay = Math.max(0, Math.min(28, Math.round(Number(closingCycleDayRaw ?? 1))));

  // Se cycleKey explícito no formato YYYY-MM-DD_YYYY-MM-DD
  if (options?.cycleKey && /^\d{4}-\d{2}-\d{2}_\d{4}-\d{2}-\d{2}$/.test(options.cycleKey.trim())) {
    const [startYmd, endYmd] = options.cycleKey.trim().split('_');
    const [sy, sm, sd] = startYmd.split('-');
    const [ey, em, ed] = endYmd.split('-');
    return {
      cycleKey: `${startYmd}_${endYmd}`,
      labelPtBr: `${sd}/${sm}/${sy} a ${ed}/${em}/${ey}`,
      closingCycleDay,
      startDate: new Date(`${startYmd}T00:00:00.000-03:00`),
      endDate: new Date(`${endYmd}T23:59:59.999-03:00`),
      startYmd,
      endYmd,
    };
  }

  // Se cycleKey no formato YYYY-MM
  let refYear: number;
  let refMonth: number; // 1..12
  let refDay: number;
  if (options?.cycleKey && /^\d{4}-\d{2}$/.test(options.cycleKey.trim())) {
    const [y, m] = options.cycleKey.trim().split('-').map(Number);
    refYear = y;
    refMonth = m;
    refDay = closingCycleDay >= 2 ? closingCycleDay : 1;
  } else {
    const now = options?.referenceDate || new Date();
    const br = new Date(now.getTime() + SAO_PAULO_OFFSET_MS);
    refYear = br.getUTCFullYear();
    refMonth = br.getUTCMonth() + 1;
    refDay = br.getUTCDate();
  }

  if (closingCycleDay <= 1) {
    const lastDay = daysInMonth(refYear, refMonth);
    const startYmd = `${refYear}-${pad2(refMonth)}-01`;
    const endYmd = `${refYear}-${pad2(refMonth)}-${pad2(lastDay)}`;
    return {
      cycleKey: `${startYmd}_${endYmd}`,
      labelPtBr: `01/${pad2(refMonth)}/${refYear} a ${pad2(lastDay)}/${pad2(refMonth)}/${refYear}`,
      closingCycleDay,
      startDate: new Date(`${startYmd}T00:00:00.000-03:00`),
      endDate: new Date(`${endYmd}T23:59:59.999-03:00`),
      startYmd,
      endYmd,
    };
  }

  // Ciclo dia X ao dia X-1 do mês seguinte
  let startYear = refYear;
  let startMonth = refMonth;
  if (refDay < closingCycleDay) {
    startMonth -= 1;
    if (startMonth < 1) {
      startMonth = 12;
      startYear -= 1;
    }
  }
  let endYear = startYear;
  let endMonth = startMonth + 1;
  if (endMonth > 12) {
    endMonth = 1;
    endYear += 1;
  }
  const endDay = closingCycleDay - 1;
  const startYmd = `${startYear}-${pad2(startMonth)}-${pad2(closingCycleDay)}`;
  const endYmd = `${endYear}-${pad2(endMonth)}-${pad2(endDay)}`;

  return {
    cycleKey: `${startYmd}_${endYmd}`,
    labelPtBr: `${pad2(closingCycleDay)}/${pad2(startMonth)}/${startYear} a ${pad2(endDay)}/${pad2(
      endMonth
    )}/${endYear}`,
    closingCycleDay,
    startDate: new Date(`${startYmd}T00:00:00.000-03:00`),
    endDate: new Date(`${endYmd}T23:59:59.999-03:00`),
    startYmd,
    endYmd,
  };
}

export async function computeEmployeeMonthlyPreview(params: {
  companyId: string;
  userId: string;
  cycle: MonthlyCycleBounds;
  opCfg?: Awaited<ReturnType<typeof getCompanyOperationalConfig>>;
  tx?: Prisma.TransactionClient;
}) {
  const db = params.tx || prisma;
  const opCfg = params.opCfg || (await getCompanyOperationalConfig(params.companyId, db as any));
  const requireReceipt = opCfg.requireSaleReceiptPhoto !== false;

  const user = await db.user.findFirst({
    where: { id: params.userId, companyId: params.companyId },
    select: {
      id: true,
      name: true,
      cpf: true,
      role: true,
      active: true,
      phone: true,
      pixKey: true,
      usesOwnCar: true,
      sellerVehicleType: true,
      sellerBookProfile: true,
      salesType: true,
      customVirginCommissionPercent: true,
      customReboloCommissionPercent: true,
      customCreditInstallmentCommissionPercent: true,
      baseSalaryCents: true,
    },
  });
  if (!user) {
    throw Object.assign(new Error('Funcionário não encontrado nesta empresa.'), { status: 404 });
  }

  const profileRole = normalizeProfileRole(user.role);
  const [rawSales, existingClosing, advCfg, advEntries, adjustments, cashProofs] = await Promise.all([
    db.sale.findMany({
      where: {
        sellerId: user.id,
        ...buildConfirmedSaleWhere(params.companyId, requireReceipt),
        date: { gte: params.cycle.startDate, lte: params.cycle.endDate },
      },
      include: {
        client: { select: { id: true, name: true, bookStatus: true, visibleCode: true, sequenceNumber: true } },
        payments: true,
        creditAgreement: true,
      },
      orderBy: { date: 'asc' },
    }),
    db.monthlyStaffClosing.findUnique({
      where: {
        companyId_userId_cycleKey: {
          companyId: params.companyId,
          userId: user.id,
          cycleKey: params.cycle.cycleKey,
        },
      },
    }),
    getCompanyAdvanceConfig(params.companyId, db as any),
    db.staffAdvanceEntry.findMany({
      where: { companyId: params.companyId, userId: user.id },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    }),
    db.monthlyClosingAdjustment.findMany({
      where: {
        companyId: params.companyId,
        userId: user.id,
        cycleKey: params.cycle.cycleKey,
        status: { not: 'CANCELLED' },
      },
      orderBy: { createdAt: 'asc' },
    }),
    db.dailyCashRepasseProof.findMany({
      where: {
        companyId: params.companyId,
        sellerId: user.id,
        referenceDate: { gte: params.cycle.startYmd, lte: params.cycle.endYmd },
      },
      orderBy: { createdAt: 'desc' },
    }),
  ]);

  const sales = rawSales.filter((s) => !isSaleCancelled(s));

  let totalSalesCents = 0;
  let cashSalesCents = 0;
  let nonCashSalesCents = 0;
  let grossCommissionCents = 0;

  if (profileRole === 'PHOTOGRAPHER') {
    const batches = await db.bookBatch.findMany({
      where: {
        photographerId: user.id,
        companyId: params.companyId,
        date: { gte: params.cycle.startDate, lte: params.cycle.endDate },
      },
      include: {
        clients: {
          select: {
            id: true,
            sales: {
              where: buildConfirmedSaleWhere(undefined, requireReceipt),
              select: { id: true, value: true, refundedAmountCents: true, saleStatus: true },
            },
          },
        },
      },
    });
    let soldBooksCount = 0;
    let producedClientsCount = 0;
    let photoNetSalesCents = 0;
    for (const b of batches) {
      producedClientsCount += b.clients.length;
      for (const c of b.clients) {
        const s = c.sales?.[0];
        if (s && !isSaleCancelled(s)) {
          soldBooksCount += 1;
          photoNetSalesCents += Math.round(getSaleNetValue(s) * 100);
        }
      }
    }
    const photoComm = resolvePhotographerCommission({
      operationalConfig: opCfg,
      booksCount: soldBooksCount > 0 ? soldBooksCount : producedClientsCount,
      netSalesCents: photoNetSalesCents,
    });
    grossCommissionCents = photoComm.commissionCents;
    totalSalesCents = photoNetSalesCents;
  } else {
    for (const s of sales) {
      const effectiveVal = getSaleNetValue(s);
      const netSaleCents = Math.round(effectiveVal * 100);
      totalSalesCents += netSaleCents;

      const saleRate = resolveHistoricalSaleCommissionRate({
        sale: { ...s, seller: user },
        operationalConfig: opCfg,
      });

      if (s.creditAgreement && s.creditAgreement.status !== 'CANCELLED') {
        const netDownCents = Math.min(netSaleCents, s.creditAgreement.downPaymentCents || 0);
        grossCommissionCents += Math.round(netDownCents * saleRate);
      } else {
        grossCommissionCents += Math.round(netSaleCents * saleRate);
      }

      for (const p of getSaleEffectivePayments(s)) {
        const pCents = Math.round(p.amount * 100);
        const m = String(p.method || '').toUpperCase();
        if (m === 'CASH' || m === 'DINHEIRO') {
          cashSalesCents += pCents;
        } else {
          nonCashSalesCents += pCents;
        }
      }
    }
  }

  const advSummary = computeUserAdvanceSummary(advEntries, advCfg);
  const baseSalaryCents = opCfg.enableBaseSalaryField ? Math.max(0, user.baseSalaryCents || 0) : 0;

  let bonusesCents = 0;
  let signedDeductionsCents = 0;
  let unsignedDeductionsCount = 0;
  let unsignedDeductionsCents = 0;

  for (const adj of adjustments) {
    if (adj.type === 'BONUS') {
      bonusesCents += adj.amountCents;
    } else if (adj.type === 'DEDUCTION') {
      if (adj.requiresSignature && adj.status !== 'SIGNED') {
        unsignedDeductionsCount += 1;
        unsignedDeductionsCents += adj.amountCents;
      } else {
        signedDeductionsCents += adj.amountCents;
      }
    }
  }

  // Conferência de Espécie em Mãos (100% do dinheiro vivo no modo mensal)
  let approvedCashTransferredCents = 0;
  let cashConvertedToAdvanceCents = 0;
  let pendingCashProofsCount = 0;
  for (const pr of cashProofs) {
    if (pr.status === 'APPROVED') {
      approvedCashTransferredCents += pr.transferredCents;
      cashConvertedToAdvanceCents += pr.retainedAsAdvanceCents;
    } else if (pr.status === 'PENDING_REVIEW') {
      pendingCashProofsCount += 1;
    }
  }
  const unverifiedCashInHandsCents = Math.max(
    0,
    cashSalesCents - approvedCashTransferredCents - cashConvertedToAdvanceCents
  );

  const availableCreditsCents = grossCommissionCents + baseSalaryCents + bonusesCents;
  const totalObligationsCents = advSummary.totalOpenCents + signedDeductionsCents;
  const estimatedNetPayoutCents = Math.max(0, availableCreditsCents - totalObligationsCents);
  const estimatedCarryoverDebtCents = Math.max(0, totalObligationsCents - availableCreditsCents);

  return {
    user: {
      id: user.id,
      name: user.name,
      cpf: user.cpf,
      role: user.role,
      profileRole,
      active: user.active,
      phone: user.phone,
      baseSalaryCents: opCfg.enableBaseSalaryField ? user.baseSalaryCents : null,
    },
    cycle: params.cycle,
    isClosed: Boolean(existingClosing && existingClosing.status === 'CLOSED'),
    closedRecord: existingClosing || null,
    salesCount: sales.length,
    totalSalesCents,
    cashSalesCents,
    nonCashSalesCents,
    cashConference: {
      cashSalesCents,
      approvedCashTransferredCents,
      cashConvertedToAdvanceCents,
      unverifiedCashInHandsCents,
      pendingCashProofsCount,
      proofs: cashProofs,
    },
    grossCommissionCents,
    baseSalaryCents,
    bonusesCents,
    signedDeductionsCents,
    unsignedDeductionsCount,
    unsignedDeductionsCents,
    openAdvancesCents: advSummary.totalOpenCents,
    pendingAdminApprovalAdvancesCount: advSummary.pendingAdminApprovalCount,
    pendingSignatureAdvancesCount: advSummary.pendingSignatureCount,
    estimatedNetPayoutCents,
    estimatedCarryoverDebtCents,
    canClose:
      !existingClosing &&
      unsignedDeductionsCount === 0 &&
      advSummary.pendingAdminApprovalCount === 0,
    blockReasons: [
      ...(existingClosing ? ['Ciclo mensal já encerrado para este funcionário.'] : []),
      ...(unsignedDeductionsCount > 0
        ? [
            `Existem ${unsignedDeductionsCount} desconto(s) extra(s) / multa(s) aguardando assinatura obrigatória do funcionário.`,
          ]
        : []),
      ...(advSummary.pendingAdminApprovalCount > 0
        ? [
            `Existem ${advSummary.pendingAdminApprovalCount} solicitação(ões) de vale aguardando aprovação ou recusa do Admin.`,
          ]
        : []),
    ],
    adjustments,
  };
}

export async function createMonthlyClosingAdjustment(params: {
  companyId: string;
  userId: string;
  cycleKey: string;
  type: 'DEDUCTION' | 'BONUS';
  category: string;
  description: string;
  occurrenceDate?: Date;
  amountCents: number;
  attachmentUrl?: string | null;
  signatureBase64?: string | null;
  signedIp?: string | null;
  createdById: string;
  createdByName: string;
}) {
  const user = await prisma.user.findFirst({
    where: { id: params.userId, companyId: params.companyId },
    select: { id: true, name: true, cpf: true, role: true },
  });
  if (!user) {
    throw Object.assign(new Error('Funcionário não encontrado nesta empresa.'), { status: 404 });
  }

  const existingClosed = await prisma.monthlyStaffClosing.findUnique({
    where: {
      companyId_userId_cycleKey: {
        companyId: params.companyId,
        userId: params.userId,
        cycleKey: params.cycleKey,
      },
    },
  });
  if (existingClosed && existingClosed.status === 'CLOSED') {
    throw Object.assign(
      new Error('Este ciclo mensal já foi fechado para o funcionário. Não é possível inserir novos ajustes nele.'),
      { status: 409 }
    );
  }

  const requiresSignature = params.type === 'DEDUCTION';
  const cleanSig = params.signatureBase64?.trim() || null;
  const now = new Date();
  const isSignedNow = !requiresSignature || Boolean(cleanSig);
  const status = isSignedNow ? 'SIGNED' : 'PENDING_STAFF_SIGNATURE';

  const result = await prisma.$transaction(async (tx) => {
    let adj = await tx.monthlyClosingAdjustment.create({
      data: {
        companyId: params.companyId,
        userId: params.userId,
        cycleKey: params.cycleKey,
        type: params.type,
        category: params.category,
        description: params.description.trim(),
        occurrenceDate: params.occurrenceDate || now,
        amountCents: params.amountCents,
        attachmentUrl: params.attachmentUrl?.trim() || null,
        requiresSignature,
        status,
        signatureBase64: cleanSig,
        signedAt: cleanSig ? now : null,
        signedByUserId: cleanSig ? params.userId : null,
        signedIp: cleanSig ? params.signedIp || null : null,
        createdById: params.createdById,
        createdByName: params.createdByName,
      },
    });

    // Se já foi assinado presencialmente (ou é bônus), gera e arquiva o PDF oficial (365 dias) para ambas as partes!
    if (isSignedNow) {
      const companyRow = await tx.company.findUnique({
        where: { id: params.companyId },
        select: { name: true, tradeName: true, cnpj: true },
      });
      const sigHash = cleanSig
        ? crypto.createHash('sha256').update(cleanSig).digest('hex').toUpperCase()
        : null;
      const catLabel = ADJUSTMENT_CATEGORY_LABELS_PT[params.category] || params.category;
      const pdfDoc = await archiveFinancialPdf({
        companyId: params.companyId,
        userId: params.userId,
        documentType: 'OCCURRENCE_DEDUCTION',
        referenceId: adj.id,
        title: `${params.type === 'DEDUCTION' ? 'Termo de Desconto / Ocorrencia' : 'Comprovante de Bonus'} - ${user.name} (${formatBrlFromCents(params.amountCents)})`,
        employeeName: user.name,
        referenceDate: adj.occurrenceDate,
        amountCents: params.amountCents,
        createdById: params.createdById,
        spec: {
          companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
          companyCnpj: companyRow?.cnpj || null,
          documentTitle:
            params.type === 'DEDUCTION'
              ? 'TERMO DE CIENCIA E DESCONTO DE OCORRENCIA / MULTA'
              : 'COMPROVANTE DE ACRESCIMO / BONUS NO ACERTO MENSAL',
          documentSubtitle: `${catLabel} • Ciclo ${params.cycleKey}`,
          protocolCode: `OCOR-${adj.id.slice(0, 8).toUpperCase()}`,
          issuedAt: now,
          sections: [
            {
              heading: 'Funcionario',
              rows: [
                { label: 'Nome', value: user.name },
                { label: 'CPF', value: user.cpf || 'Nao informado' },
                { label: 'Cargo / Perfil', value: user.role },
              ],
            },
            {
              heading: 'Detalhes da Ocorrencia',
              rows: [
                { label: 'Tipo', value: params.type === 'DEDUCTION' ? 'Desconto no Acerto' : 'Acrescimo / Bonus' },
                { label: 'Categoria', value: catLabel },
                { label: 'Valor', value: formatBrlFromCents(params.amountCents) },
                { label: 'Descricao', value: adj.description },
                { label: 'Ciclo de Referencia', value: params.cycleKey },
                { label: 'Lancado por', value: params.createdByName },
              ],
            },
          ],
          legalClause:
            params.type === 'DEDUCTION'
              ? 'Declaro plena ciencia da ocorrencia descrita acima e autorizo expressamente o desconto integral deste valor no fechamento mensal de comissoes e/ou saldo devedor junto a empresa.'
              : 'Registro administrativo de acrescimo/bonus vinculado ao ciclo mensal do funcionario.',
          signatureInfo: requiresSignature
            ? {
                signed: true,
                signerName: user.name,
                signedAt: adj.signedAt || now,
                signedIp: adj.signedIp || null,
                signatureHash: sigHash,
              }
            : undefined,
        },
        metadata: {
          adjustmentId: adj.id,
          type: params.type,
          category: params.category,
          cycleKey: params.cycleKey,
        },
        tx,
      });

      adj = await tx.monthlyClosingAdjustment.update({
        where: { id: adj.id },
        data: { pdfDocumentId: pdfDoc.id },
      });
    } else {
      // Notifica o funcionário para assinar remotamente a ocorrência/multa
      await tx.notification
        .create({
          data: {
            companyId: params.companyId,
            senderId: params.createdById,
            recipientId: params.userId,
            title: `Assinatura Obrigatória: ${ADJUSTMENT_CATEGORY_LABELS_PT[params.category] || 'Desconto'}`,
            message: `Foi registrado um desconto de ${formatBrlFromCents(params.amountCents)} (${adj.description}) no ciclo ${params.cycleKey}. Acesse o app para conferir e assinar.`,
            type: 'ADJUSTMENT_SIGNATURE_REQUIRED',
            status: 'UNREAD',
            actionData: { adjustmentId: adj.id, cycleKey: params.cycleKey },
          },
        })
        .catch(() => {});
    }

    return adj;
  });

  return result;
}

export async function signMonthlyClosingAdjustment(params: {
  companyId: string;
  adjustmentId: string;
  signerUserId: string;
  signerRole: string;
  signatureBase64: string;
  signedIp?: string | null;
}) {
  const cleanSig = String(params.signatureBase64 || '').trim();
  if (cleanSig.length < 20) {
    throw Object.assign(new Error('Assinatura digital válida em tela cheia é obrigatória.'), { status: 400 });
  }

  return await prisma.$transaction(async (tx) => {
    const existing = await tx.monthlyClosingAdjustment.findFirst({
      where: { id: params.adjustmentId, companyId: params.companyId },
    });
    if (!existing) {
      throw Object.assign(new Error('Ocorrência/desconto não encontrada.'), { status: 404 });
    }
    const isAdmin = ['ADMIN', 'COMPANY_ADMIN', 'SUPERVISOR', 'SUPER_ADMIN'].includes(
      String(params.signerRole || '').toUpperCase()
    );
    if (!isAdmin && existing.userId !== params.signerUserId) {
      throw Object.assign(new Error('Você só pode assinar ocorrências vinculadas à sua conta.'), { status: 403 });
    }
    if (existing.status === 'SIGNED') {
      return existing;
    }
    if (existing.status === 'CANCELLED') {
      throw Object.assign(new Error('Ocorrência já foi cancelada.'), { status: 409 });
    }

    const now = new Date();
    const [companyRow, targetUser] = await Promise.all([
      tx.company.findUnique({
        where: { id: params.companyId },
        select: { name: true, tradeName: true, cnpj: true },
      }),
      tx.user.findUnique({
        where: { id: existing.userId },
        select: { name: true, cpf: true, role: true },
      }),
    ]);

    const sigHash = crypto.createHash('sha256').update(cleanSig).digest('hex').toUpperCase();
    const catLabel = ADJUSTMENT_CATEGORY_LABELS_PT[existing.category] || existing.category;

    const pdfDoc = await archiveFinancialPdf({
      companyId: params.companyId,
      userId: existing.userId,
      documentType: 'OCCURRENCE_DEDUCTION',
      referenceId: existing.id,
      title: `Termo Assinado (${catLabel}) - ${targetUser?.name || 'Funcionario'} (${formatBrlFromCents(existing.amountCents)})`,
      employeeName: targetUser?.name || 'Funcionario',
      referenceDate: existing.occurrenceDate,
      amountCents: existing.amountCents,
      createdById: params.signerUserId,
      spec: {
        companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
        companyCnpj: companyRow?.cnpj || null,
        documentTitle: 'TERMO DE CIENCIA E DESCONTO DE OCORRENCIA / MULTA',
        documentSubtitle: `${catLabel} • Ciclo ${existing.cycleKey}`,
        protocolCode: `OCOR-${existing.id.slice(0, 8).toUpperCase()}`,
        issuedAt: now,
        sections: [
          {
            heading: 'Funcionario',
            rows: [
              { label: 'Nome', value: targetUser?.name || 'Funcionario' },
              { label: 'CPF', value: targetUser?.cpf || 'Nao informado' },
              { label: 'Cargo / Perfil', value: targetUser?.role || 'STAFF' },
            ],
          },
          {
            heading: 'Detalhes da Ocorrencia',
            rows: [
              { label: 'Categoria', value: catLabel },
              { label: 'Valor', value: formatBrlFromCents(existing.amountCents) },
              { label: 'Descricao', value: existing.description },
              { label: 'Ciclo de Referencia', value: existing.cycleKey },
              { label: 'Lancado por', value: existing.createdByName || 'Administracao' },
            ],
          },
        ],
        legalClause:
          'Declaro plena ciencia da ocorrencia descrita acima e autorizo expressamente o desconto integral deste valor no fechamento mensal de comissoes e/ou saldo devedor junto a empresa.',
        signatureInfo: {
          signed: true,
          signerName: targetUser?.name || 'Funcionario',
          signedAt: now,
          signedIp: params.signedIp || null,
          signatureHash: sigHash,
        },
      },
      metadata: {
        adjustmentId: existing.id,
        category: existing.category,
        cycleKey: existing.cycleKey,
        signedRemotely: !isAdmin,
      },
      tx,
    });

    const updated = await tx.monthlyClosingAdjustment.update({
      where: { id: existing.id },
      data: {
        status: 'SIGNED',
        signatureBase64: cleanSig,
        signedAt: now,
        signedByUserId: params.signerUserId,
        signedIp: params.signedIp || null,
        pdfDocumentId: pdfDoc.id,
      },
    });

    await recordOperationalAuditEvent(
      {
        companyId: params.companyId,
        category: 'PAYMENT',
        action: 'MONTHLY_ADJUSTMENT_SIGNED',
        entityType: 'MonthlyClosingAdjustment',
        entityReference: `OCOR-${updated.id.slice(0, 8)}`,
        entityId: updated.id,
        newValues: {
          userId: updated.userId,
          category: updated.category,
          amountCents: updated.amountCents,
          pdfDocumentId: pdfDoc.id,
        },
        authorUserId: params.signerUserId,
        authorName: targetUser?.name || 'Funcionario',
        authorRole: params.signerRole,
        ipAddress: params.signedIp || null,
      },
      tx
    );

    return updated;
  });
}

export async function closeEmployeeMonthlyCycle(params: {
  companyId: string;
  userId: string;
  cycleKey?: string | null;
  notes?: string | null;
  paymentNote?: string | null;
  idempotencyKey?: string | null;
  actorUserId: string;
  actorName: string;
  ipAddress?: string | null;
}) {
  return await prisma.$transaction(
    async (tx) => {
      if (params.idempotencyKey) {
        const existingIdem = await tx.monthlyStaffClosing.findUnique({
          where: { idempotencyKey: params.idempotencyKey },
        });
        if (existingIdem) {
          return { closing: existingIdem, deduplicated: true };
        }
      }

      const opCfg = await getCompanyOperationalConfig(params.companyId, tx as any);
      const cycle = resolveMonthlyCycleBounds(opCfg.closingCycleDay, {
        cycleKey: params.cycleKey,
      });

      const preview = await computeEmployeeMonthlyPreview({
        companyId: params.companyId,
        userId: params.userId,
        cycle,
        opCfg,
        tx,
      });

      if (preview.isClosed) {
        throw Object.assign(
          new Error('Este ciclo mensal já foi fechado anteriormente para este funcionário.'),
          { status: 409, code: 'CYCLE_ALREADY_CLOSED' }
        );
      }

      if (preview.unsignedDeductionsCount > 0) {
        throw Object.assign(
          new Error(
            `Não é possível fechar o ciclo: existem ${preview.unsignedDeductionsCount} desconto(s) extra(s)/multa(s) aguardando assinatura obrigatória do funcionário.`
          ),
          { status: 409, code: 'UNSIGNED_ADJUSTMENTS_PENDING' }
        );
      }

      if (preview.pendingAdminApprovalAdvancesCount > 0) {
        throw Object.assign(
          new Error(
            `Existem ${preview.pendingAdminApprovalAdvancesCount} solicitação(ões) de vale aguardando aprovação ou recusa do Admin antes do fechamento.`
          ),
          { status: 409, code: 'PENDING_ADVANCE_APPROVALS' }
        );
      }

      const availableCreditsCents =
        preview.grossCommissionCents + preview.baseSalaryCents + preview.bonusesCents;
      const openAdvancesCents = preview.openAdvancesCents;
      const signedDeductionsCents = preview.signedDeductionsCents;
      const totalObligationsCents = openAdvancesCents + signedDeductionsCents;

      // Abatimento determinístico:
      // 1) Abate primeiro os descontos extras (multas/ocorrências) e depois os vales;
      //    qualquer excesso além dos créditos do mês permanece exatamente no saldo devedor do funcionário.
      const netPayoutCents = Math.max(0, availableCreditsCents - totalObligationsCents);
      const carryoverDebtCents = Math.max(0, totalObligationsCents - availableCreditsCents);

      // Quanto conseguimos abater dos vales já abertos ou se faltou crédito para cobrir as multas extras
      const creditsAfterExtraDeductions = availableCreditsCents - signedDeductionsCents;
      let advancesDeductedCents = 0;
      let unpaidExtraDeductionsToDebtCents = 0;

      if (creditsAfterExtraDeductions >= 0) {
        advancesDeductedCents = Math.min(openAdvancesCents, creditsAfterExtraDeductions);
      } else {
        advancesDeductedCents = 0;
        unpaidExtraDeductionsToDebtCents = Math.abs(creditsAfterExtraDeductions);
      }

      const now = new Date();
      let closing = await tx.monthlyStaffClosing.create({
        data: {
          companyId: params.companyId,
          userId: params.userId,
          profileRole: preview.user.profileRole,
          cycleKey: cycle.cycleKey,
          cycleStartDate: cycle.startDate,
          cycleEndDate: cycle.endDate,
          closingCycleDay: cycle.closingCycleDay,
          status: 'CLOSED',
          salesCount: preview.salesCount,
          totalSalesCents: preview.totalSalesCents,
          cashSalesCents: preview.cashSalesCents,
          nonCashSalesCents: preview.nonCashSalesCents,
          grossCommissionCents: preview.grossCommissionCents,
          baseSalaryCents: preview.baseSalaryCents,
          bonusesCents: preview.bonusesCents,
          extraDeductionsCents: signedDeductionsCents,
          advancesDeductedCents,
          netPayoutCents,
          carryoverDebtCents,
          notes: params.notes?.trim() || null,
          paymentNote: params.paymentNote?.trim() || null,
          closedByUserId: params.actorUserId,
          closedByName: params.actorName,
          closedAt: now,
          idempotencyKey: params.idempotencyKey || null,
        },
      });

      // Vincula os ajustes assinados deste ciclo ao fechamento consolidado
      if (preview.adjustments.length > 0) {
        await tx.monthlyClosingAdjustment.updateMany({
          where: { id: { in: preview.adjustments.map((a) => a.id) } },
          data: { monthlyStaffClosingId: closing.id },
        });
      }

      // Se houve abatimento de vales em aberto, grava CREDIT imutável vinculado ao fechamento
      if (advancesDeductedCents > 0) {
        await settleAdvance({
          companyId: params.companyId,
          userId: params.userId,
          amountCents: advancesDeductedCents,
          category: 'SETTLEMENT',
          notes: `Abatimento automático no Fechamento Mensal (${cycle.labelPtBr})`,
          closingReference: `monthly_staff_closing_${closing.id}`,
          createdById: params.actorUserId,
          createdByName: params.actorName,
          tx,
        });
        await tx.staffAdvanceEntry.updateMany({
          where: {
            companyId: params.companyId,
            closingReference: `monthly_staff_closing_${closing.id}`,
          },
          data: { monthlyStaffClosingId: closing.id },
        });
      }

      // Se multas/descontos extras excederam a comissão+bônus, lança o saldo residual no saldo devedor do funcionário
      if (unpaidExtraDeductionsToDebtCents > 0) {
        await createDebitAdvance({
          companyId: params.companyId,
          userId: params.userId,
          profileRole: preview.user.profileRole,
          category: 'ADJUSTMENT_DIVERGENCE',
          amountCents: unpaidExtraDeductionsToDebtCents,
          status: 'APPROVED',
          originMode: 'ADMIN_IN_PERSON',
          notes: `Saldo devedor remanescente de descontos/multas no Fechamento Mensal (${cycle.labelPtBr})`,
          monthlyStaffClosingId: closing.id,
          closingReference: `monthly_closing_excess_debt_${closing.id}`,
          createdById: params.actorUserId,
          createdByName: params.actorName,
          generatePdf: false,
          tx,
        });
      }

      // Gera e arquiva o PDF Consolidado do Fechamento Mensal (retenção 365 dias)
      const companyRow = await tx.company.findUnique({
        where: { id: params.companyId },
        select: { name: true, tradeName: true, cnpj: true },
      });

      const adjustmentRows = preview.adjustments.map((a) => ({
        label: `${a.type === 'DEDUCTION' ? 'Desconto' : 'Bonus'} (${ADJUSTMENT_CATEGORY_LABELS_PT[a.category] || a.category})`,
        value: `${a.type === 'DEDUCTION' ? '-' : '+'}${formatBrlFromCents(a.amountCents)} — ${a.description}`,
      }));

      const pdfDoc = await archiveFinancialPdf({
        companyId: params.companyId,
        userId: params.userId,
        documentType: 'MONTHLY_CLOSING',
        referenceId: closing.id,
        title: `Fechamento Mensal (${cycle.labelPtBr}) - ${preview.user.name}`,
        employeeName: preview.user.name,
        referenceDate: cycle.endDate,
        amountCents: netPayoutCents > 0 ? netPayoutCents : -carryoverDebtCents,
        createdById: params.actorUserId,
        spec: {
          companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
          companyCnpj: companyRow?.cnpj || null,
          documentTitle: 'EXTRATO CONSOLIDADO DE FECHAMENTO MENSAL',
          documentSubtitle: `Ciclo ${cycle.labelPtBr} • Funcionario: ${preview.user.name}`,
          protocolCode: `FECH-${closing.id.slice(0, 8).toUpperCase()}`,
          issuedAt: now,
          sections: [
            {
              heading: 'Identificacao',
              rows: [
                { label: 'Funcionario', value: preview.user.name },
                { label: 'CPF', value: preview.user.cpf || 'Nao informado' },
                { label: 'Cargo / Perfil', value: preview.user.role },
                { label: 'Periodo do Ciclo', value: cycle.labelPtBr },
              ],
            },
            {
              heading: 'Producao e Creditos do Ciclo',
              rows: [
                { label: 'Vendas Confirmadas', value: `${preview.salesCount} venda(s)` },
                { label: 'Volume Total Vendido', value: formatBrlFromCents(preview.totalSalesCents) },
                { label: 'Vendas em Dinheiro Vivo', value: formatBrlFromCents(preview.cashSalesCents) },
                { label: 'Vendas Cartao / Pix / Outros', value: formatBrlFromCents(preview.nonCashSalesCents) },
                { label: 'Comissao Bruta do Ciclo', value: formatBrlFromCents(preview.grossCommissionCents) },
                ...(preview.baseSalaryCents > 0
                  ? [{ label: 'Salario Base Informado', value: formatBrlFromCents(preview.baseSalaryCents) }]
                  : []),
                ...(preview.bonusesCents > 0
                  ? [{ label: 'Bonus / Acrescimos', value: `+${formatBrlFromCents(preview.bonusesCents)}` }]
                  : []),
              ],
            },
            {
              heading: 'Vales e Descontos Aplicados',
              rows: [
                { label: 'Vales em Aberto Antes', value: formatBrlFromCents(openAdvancesCents) },
                { label: 'Vales Abatidos no Ciclo', value: `-${formatBrlFromCents(advancesDeductedCents)}` },
                { label: 'Descontos Extras / Multas', value: `-${formatBrlFromCents(signedDeductionsCents)}` },
                ...adjustmentRows,
              ],
            },
            {
              heading: 'Resultado Final do Fechamento',
              rows: [
                { label: 'Liquido a Pagar ao Funcionario', value: formatBrlFromCents(netPayoutCents) },
                {
                  label: 'Saldo Devedor Remanescente',
                  value:
                    carryoverDebtCents > 0
                      ? `${formatBrlFromCents(carryoverDebtCents)} (mantido em aberto para abater/quitar)`
                      : 'R$ 0,00 (quitado)',
                },
                { label: 'Fechado e Validado por', value: params.actorName },
                { label: 'Observacoes', value: params.notes?.trim() || params.paymentNote?.trim() || 'Sem observacoes' },
              ],
            },
          ],
          legalClause:
            'Extrato consolidado imutavel emitido pelo Lumora System com aval administrativo. Os valores de vales e ocorrencias assinadas encontram-se lastreados pelos respectivos termos digitais arquivados por 365 dias.',
        },
        metadata: {
          monthlyClosingId: closing.id,
          cycleKey: cycle.cycleKey,
          netPayoutCents,
          carryoverDebtCents,
        },
        tx,
      });

      closing = await tx.monthlyStaffClosing.update({
        where: { id: closing.id },
        data: { pdfDocumentId: pdfDoc.id },
      });

      await recordOperationalAuditEvent(
        {
          companyId: params.companyId,
          category: 'PAYMENT',
          action: 'MONTHLY_STAFF_CLOSING_CLOSED',
          entityType: 'MonthlyStaffClosing',
          entityReference: `FECH-${closing.id.slice(0, 8)}`,
          entityId: closing.id,
          newValues: {
            userId: params.userId,
            cycleKey: cycle.cycleKey,
            grossCommissionCents: preview.grossCommissionCents,
            advancesDeductedCents,
            extraDeductionsCents: signedDeductionsCents,
            netPayoutCents,
            carryoverDebtCents,
            pdfDocumentId: pdfDoc.id,
          },
          reason: params.notes?.trim() || 'Fechamento mensal consolidado pelo Administrador',
          authorUserId: params.actorUserId,
          authorName: params.actorName,
          authorRole: 'ADMIN',
          ipAddress: params.ipAddress || null,
        },
        tx
      );

      return { closing, deduplicated: false, pdfDocumentId: pdfDoc.id };
    },
    {
      isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
      timeout: 30000,
    }
  );
}
