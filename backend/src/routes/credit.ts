import { Router, Response } from 'express';
import { randomUUID } from 'crypto';
import { prisma, Prisma } from '../services/prisma';
import { authenticateToken, AuthRequest, requireAdminOrSupervisor } from '../middleware/authMiddleware';
import { requireCompanyFeature } from '../middleware/companyFeatureMiddleware';
import { webhookRateLimiter } from '../middleware/securityMiddleware';
import { getBrtDateString, toBrtEndOfDay } from '../utils/brtDate';
import { calculateCreditSchedule, validateCpf } from '../services/creditService';
import {
  getCompanyAsaasConfig,
  getCompanyAsaasConfigForExistingCharge,
  syncAsaasCustomer,
  createAsaasChargeForInstallment,
  notifyAsaasReceiveInCash,
  updateAsaasPayment,
  cancelAsaasPayment,
  refundAsaasPayment,
} from '../services/asaasService';
import { processAsaasWebhookEvent } from '../services/asaasWebhookProcessor';
import { recordOperationalAuditEvent } from '../services/operationalAuditService';
import { invalidateAndReissueConfirmationOnSaleChange } from '../services/buyerConfirmationService';
import { getCompanyOperationalConfig } from '../services/companyOperationalConfigService';
import { resolveCompanyDisplayName } from '../constants/companyClassification';
import {
  listSerasaAgreements,
  getAgreementSerasaDetails,
  requestSerasaNegativation,
  transitionSerasaNegativationRecord,
  triggerAutoSerasaRemovalOnDebtChange,
} from '../services/serasaNegativationService';
import {
  getCompetenceRange,
  getCompetenceForDate,
  isCompetenceEnded,
  getRelevantCompetences,
  calculateSellerMonthlyCreditClosing,
  processMonthlyCreditClosing,
  recordMonthlyCreditPayout,
  handleCreditPaymentReversalCommission,
  getSellerFourCommissionStates,
  getCompanyClosingSchedule,
  toBrtStartOfDay,
} from '../services/monthlyCreditClosingService';

const router = Router();


/**
 * Middleware para bloquear acesso de perfis sem permissão ao crediário (ex: PHOTOGRAPHER).
 */
function requireCreditAccess(req: AuthRequest, res: Response, next: any) {
  if (req.user?.role === 'PHOTOGRAPHER') {
    return res.status(403).json({ error: 'Acesso negado: fotógrafos não têm acesso ao módulo de crediário.' });
  }
  next();
}

/**
 * Verifica se o usuário tem privilégios administrativos/gerenciais
 */
function isUserAdmin(req: AuthRequest): boolean {
  const role = req.user?.role || '';
  return ['COMPANY_ADMIN', 'ADMIN', 'SUPER_ADMIN', 'SUPERVISOR', 'SELLER_MANAGER'].includes(role);
}

/**
 * Permissão estrita para baixa em lote e edição de parcelas/boletos.
 * Restrito a ADMIN, COMPANY_ADMIN e SUPER_ADMIN (bloqueia SELLER, PHOTOGRAPHER e demais com 403).
 */
function isStrictCreditAdmin(req: AuthRequest): boolean {
  const role = String(req.user?.role || '').toUpperCase();
  return ['ADMIN', 'COMPANY_ADMIN', 'SUPER_ADMIN'].includes(role);
}

/**
 * GET /api/credit/overview
 * Visão consolidada para o Painel Administrativo de Crediário e Cobranças
 * Restrito: Vendedor só enxerga métricas de sua própria carteira
 */
router.get('/overview', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const isAdmin = isUserAdmin(req);
    const { sellerId: querySellerId, startDate, endDate } = req.query as {
      sellerId?: string;
      startDate?: string;
      endDate?: string;
    };

    // Vendedor comum só vê a própria carteira
    if (!isAdmin && querySellerId && querySellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: você só pode consultar dados da sua própria carteira' });
      return;
    }

    const effectiveSellerId = isAdmin ? (querySellerId || undefined) : req.user?.id;

    const whereAgreement: any = {
      ...(companyId ? { companyId } : {}),
      ...(effectiveSellerId ? { sellerId: effectiveSellerId } : {}),
    };

    const now = new Date();

    // 1. Saldo total a receber em contratos ativos
    const activeAgreements = await prisma.creditAgreement.findMany({
      where: {
        ...whereAgreement,
        status: { in: ['ACTIVE', 'RENEGOTIATED'] },
      },
      select: {
        remainingPrincipalCents: true,
        installments: {
          where: {
            status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
          select: {
            dueDate: true,
            amountCents: true,
            paidCents: true,
          },
        },
      },
    });

    const totalRemainingCents = activeAgreements.reduce((sum, a) => sum + a.remainingPrincipalCents, 0);

    // 2. Principal vencido (parcelas com dueDate < now e não totalmente pagas)
    let totalOverdueCents = 0;
    let overdueInstallmentsCount = 0;

    for (const a of activeAgreements) {
      for (const inst of a.installments) {
        if (new Date(inst.dueDate) < now) {
          const unpaid = inst.amountCents - inst.paidCents;
          if (unpaid > 0) {
            totalOverdueCents += unpaid;
            overdueInstallmentsCount++;
          }
        }
      }
    }

    // 3. Recebimentos do período
    const wherePayments: any = {
      ...(companyId ? { companyId } : {}),
      isReversed: false,
    };
    if (effectiveSellerId) {
      wherePayments.agreement = { sellerId: effectiveSellerId };
    }
    if (startDate || endDate) {
      wherePayments.paidAt = {};
      if (startDate) wherePayments.paidAt.gte = startDate.length <= 10 ? toBrtStartOfDay(startDate) : new Date(startDate);
      if (endDate) {
        wherePayments.paidAt.lte = endDate.length <= 10 ? toBrtEndOfDay(endDate) : new Date(endDate);
      }
    }

    const periodPayments = await prisma.creditPayment.findMany({
      where: wherePayments,
      select: { amountCents: true },
    });
    const periodReceivedCents = periodPayments.reduce((sum, p) => sum + p.amountCents, 0);

    // 4. Comissões liberadas ainda não pagas
    const whereCommissions: any = {
      ...(companyId ? { companyId } : {}),
      status: 'RELEASED',
      isReversed: false,
      ...(effectiveSellerId ? { sellerId: effectiveSellerId } : {}),
    };
    const releasedCommissions = await prisma.creditCommission.findMany({
      where: whereCommissions,
      select: { amountCents: true },
    });
    const pendingCommissionCents = releasedCommissions.reduce((sum, c) => sum + c.amountCents, 0);

    // 5. Inadimplência calculada com fórmula explícita
    const delinquencyRate = totalRemainingCents > 0
      ? Number(((totalOverdueCents / totalRemainingCents) * 100).toFixed(2))
      : 0;

    res.json({
      totalRemainingPrincipal: Number((totalRemainingCents / 100).toFixed(2)),
      totalOverduePrincipal: Number((totalOverdueCents / 100).toFixed(2)),
      overdueInstallmentsCount,
      periodReceived: Number((periodReceivedCents / 100).toFixed(2)),
      pendingCommissions: Number((pendingCommissionCents / 100).toFixed(2)),
      delinquencyRate,
      delinquencyFormula: 'Taxa de Inadimplência = (Principal Vencido Não Pago / Saldo Total a Receber) * 100. Considera apenas parcelas com vencimento estritamente expirado.',
    });
  } catch (error: any) {
    console.error('Error fetching credit overview:', error);
    res.status(500).json({ error: error.message || 'Erro ao carregar visão geral do crediário' });
  }
});

/**
 * GET /api/credit/sellers-summary
 * Lista resumo de todos os vendedores que possuem contratos de crediário (para os Cards do Admin)
 * Inclui vendedores inativos que possuem carteira histórica
 */
router.get('/sellers-summary', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const { startDate, endDate, competence, context } = req.query as {
      startDate?: string;
      endDate?: string;
      competence?: string;
      context?: string;
    };

    const now = new Date();

    // Filtro estrito: apenas papéis comerciais (SELLER e SELLER_MANAGER) da empresa autenticada.
    // Exclui completamente SUPER_ADMIN, ADMIN e demais papéis não vendedores.
    const userWhere: Prisma.UserWhereInput = {
      companyId: companyId || undefined,
      role: { in: ['SELLER', 'SELLER_MANAGER'] },
    };

    // Caso 1: Contexto de Fechamento Mensal (10%) ou competência informada
    if (context === 'MONTHLY_CLOSING' || (competence && competence.trim().length > 0)) {
      const hasSpecificComp =
        competence &&
        competence.trim().length > 0 &&
        competence.trim().toUpperCase() !== 'ALL' &&
        competence.trim().toUpperCase() !== 'TODAS';

      let eligibleIds: string[] = [];

      if (hasSpecificComp) {
        const targetComp = competence!.trim();
        const { startDate: compStart, endDate: compEnd } = getCompetenceRange(targetComp);

        // Identificar vendedores com movimentação financeira na competência:
        const payments = await prisma.creditPayment.findMany({
          where: {
            companyId: companyId || undefined,
            isReversed: false,
            paidAt: { gte: compStart, lt: compEnd },
          },
          include: { agreement: { select: { sellerId: true } } },
        });
        const paymentSellerIds = payments.map((p) => p.agreement?.sellerId).filter(Boolean) as string[];

        const commissions = await prisma.creditCommission.findMany({
          where: {
            companyId: companyId || undefined,
            createdAt: { gte: compStart, lt: compEnd },
          },
          select: { sellerId: true },
        });
        const commissionSellerIds = commissions.map((c) => c.sellerId);

        const adjustments = await prisma.creditCommissionAdjustment.findMany({
          where: {
            companyId: companyId || undefined,
            createdAt: { gte: compStart, lt: compEnd },
          },
          select: { sellerId: true },
        });
        const adjustmentSellerIds = adjustments.map((a) => a.sellerId);

        const closings = await prisma.monthlyCreditClosing.findMany({
          where: {
            companyId: companyId || undefined,
            competence: targetComp,
          },
          select: { sellerId: true },
        });
        const closingSellerIds = closings.map((cl: { sellerId: string }) => cl.sellerId);

        eligibleIds = Array.from(
          new Set([
            ...paymentSellerIds,
            ...commissionSellerIds,
            ...adjustmentSellerIds,
            ...closingSellerIds,
          ])
        );
      } else {
        // Todas as competências: universo completo de vendedores com movimentação no crediário
        const payments = await prisma.creditPayment.findMany({
          where: {
            companyId: companyId || undefined,
            isReversed: false,
          },
          include: { agreement: { select: { sellerId: true } } },
        });
        const paymentSellerIds = payments.map((p) => p.agreement?.sellerId).filter(Boolean) as string[];

        const commissions = await prisma.creditCommission.findMany({
          where: {
            companyId: companyId || undefined,
          },
          select: { sellerId: true },
        });
        const commissionSellerIds = commissions.map((c) => c.sellerId);

        const adjustments = await prisma.creditCommissionAdjustment.findMany({
          where: {
            companyId: companyId || undefined,
          },
          select: { sellerId: true },
        });
        const adjustmentSellerIds = adjustments.map((a) => a.sellerId);

        const closings = await prisma.monthlyCreditClosing.findMany({
          where: {
            companyId: companyId || undefined,
          },
          select: { sellerId: true },
        });
        const closingSellerIds = closings.map((cl: { sellerId: string }) => cl.sellerId);

        eligibleIds = Array.from(
          new Set([
            ...paymentSellerIds,
            ...commissionSellerIds,
            ...adjustmentSellerIds,
            ...closingSellerIds,
          ])
        );
      }

      if (eligibleIds.length === 0) {
        res.json([]);
        return;
      }

      userWhere.id = { in: eligibleIds };
    } else {
      // Caso 2: Carteira / Contratos de Crediário por período
      const agreementWhere: Prisma.CreditAgreementWhereInput = {
        companyId: companyId || undefined,
      };

      if (startDate || endDate) {
        agreementWhere.createdAt = {};
        if (startDate) {
          agreementWhere.createdAt.gte = startDate.length <= 10 ? toBrtStartOfDay(startDate) : new Date(startDate);
        }
        if (endDate) {
          agreementWhere.createdAt.lte = endDate.length <= 10 ? toBrtEndOfDay(endDate) : new Date(endDate);
        }
      }

      userWhere.creditAgreementsSeller = {
        some: agreementWhere,
      };
    }

    const sellers = await prisma.user.findMany({
      where: userWhere,
      select: {
        id: true,
        name: true,
        active: true,
        sellerBlocked: true,
        sellerBlockedReason: true,
        creditAgreementsSeller: {
          where: companyId ? { companyId } : undefined,
          select: {
            id: true,
            status: true,
            remainingPrincipalCents: true,
            installments: {
              where: {
                status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
              },
              select: {
                dueDate: true,
                amountCents: true,
                paidCents: true,
              },
            },
          },
        },
        creditCommissions: {
          where: {
            status: 'RELEASED',
            isReversed: false,
          },
          select: { amountCents: true },
        },
        creditCommissionAdjustments: {
          where: {
            status: 'PENDING',
          },
          select: { amountCents: true },
        },
      },
      orderBy: { name: 'asc' },
    });

    const summary = sellers.map((s) => {
      let saldoAReceberCents = 0;
      let valorVencidoCents = 0;

      for (const a of s.creditAgreementsSeller) {
        if (a.status === 'ACTIVE' || a.status === 'RENEGOTIATED') {
          saldoAReceberCents += a.remainingPrincipalCents;
          for (const inst of a.installments) {
            if (new Date(inst.dueDate) < now) {
              const unpaid = inst.amountCents - inst.paidCents;
              if (unpaid > 0) valorVencidoCents += unpaid;
            }
          }
        }
      }

      const comissaoLiberadaCents = s.creditCommissions.reduce((sum: number, c: { amountCents: number }) => sum + c.amountCents, 0);
      // Ajustes de estorno podem estar armazenados como negativos (-Math.abs) ou legados positivos;
      // usamos Math.abs para garantir que o débito seja SEMPRE descontado, nunca somado.
      const comissaoPendenteAjustesCents = s.creditCommissionAdjustments.reduce((sum: number, adj: { amountCents: number }) => sum + Math.abs(adj.amountCents), 0);
      const comissaoLiquidaPagarCents = Math.max(0, comissaoLiberadaCents - comissaoPendenteAjustesCents);

      const totalRemainingPrincipal = Number((saldoAReceberCents / 100).toFixed(2));
      const totalOverduePrincipal = Number((valorVencidoCents / 100).toFixed(2));
      const netCommissionPayable = Number((comissaoLiquidaPagarCents / 100).toFixed(2));

      return {
        sellerId: s.id,
        sellerName: s.name,
        active: s.active,
        isActive: s.active,
        sellerBlocked: Boolean(s.sellerBlocked),
        sellerBlockedReason: s.sellerBlockedReason || null,
        totalAgreements: s.creditAgreementsSeller.length,
        saldoAReceberCents,
        valorVencidoCents,
        comissaoLiberadaCents,
        comissaoPendenteAjustesCents,
        comissaoLiquidaPagarCents,
        totalRemainingPrincipal,
        totalOverduePrincipal,
        netCommissionPayable,
      };
    });

    res.json(summary);
  } catch (error: any) {
    console.error('Error fetching sellers summary:', error);
    res.status(500).json({ error: error.message || 'Erro ao carregar resumo de vendedores' });
  }
});

/**
 * GET /api/credit/agreements
 * Listagem de contratos com filtros e restrição estrita por carteira
 */
router.get('/agreements', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const isAdmin = isUserAdmin(req);
    const { search, status, sellerId, dateFilterType, startDate, endDate, date } = req.query as {
      search?: string;
      status?: string;
      sellerId?: string;
      dateFilterType?: 'DUE_DATE' | 'PAYMENT_DATE' | 'COMMISSION_DATE';
      startDate?: string;
      endDate?: string;
      date?: string;
    };

    // Vendedor comum só vê a própria carteira
    if (!isAdmin && sellerId && sellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: você só pode consultar contratos da sua própria carteira' });
      return;
    }

    const effectiveSellerId = isAdmin ? (sellerId || undefined) : req.user?.id;

    const where: any = {
      ...(companyId ? { companyId } : {}),
      ...(effectiveSellerId ? { sellerId: effectiveSellerId } : {}),
    };

    if (status && status !== 'ALL') {
      if (status === 'OVERDUE' || status === 'COLLECTION_QUEUE') {
        where.status = { in: ['ACTIVE', 'RENEGOTIATED'] };
        where.installments = {
          some: {
            dueDate: { lt: new Date() },
            status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
        };
      } else if (status === 'DUE_TODAY') {
        let brYmd: string;
        const m = String(date || '').trim().match(/^(\d{4})-(\d{2})-(\d{2})/);
        if (m) {
          brYmd = `${m[1]}-${m[2]}-${m[3]}`;
        } else {
          const brNow = new Date(Date.now() - 3 * 60 * 60 * 1000);
          brYmd = `${brNow.getUTCFullYear()}-${String(brNow.getUTCMonth() + 1).padStart(2, '0')}-${String(brNow.getUTCDate()).padStart(2, '0')}`;
        }
        const todayStart = new Date(`${brYmd}T00:00:00.000-03:00`);
        const todayEnd = new Date(`${brYmd}T23:59:59.999-03:00`);
        where.status = { in: ['ACTIVE', 'RENEGOTIATED'] };
        where.installments = {
          some: {
            dueDate: { gte: todayStart, lte: todayEnd },
            status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
        };
      } else {
        where.status = status;
      }
    }

    if (search && search.trim()) {
      const q = search.trim();
      where.OR = [
        { buyerName: { contains: q, mode: 'insensitive' } },
        { buyerCpf: { contains: q } },
        { city: { contains: q, mode: 'insensitive' } },
        { client: { sequenceNumber: { contains: q, mode: 'insensitive' } } },
        { client: { visibleCode: { contains: q, mode: 'insensitive' } } },
        { seller: { name: { contains: q, mode: 'insensitive' } } },
      ];
    }

    // Filtros de período refinados (âncora BRT America/Sao_Paulo -03:00)
    if (dateFilterType && (startDate || endDate)) {
      const start = startDate
        ? (startDate.length <= 10 ? toBrtStartOfDay(startDate) : new Date(startDate))
        : undefined;
      let end: Date | undefined;
      if (endDate) {
        end = endDate.length <= 10 ? toBrtEndOfDay(endDate) : new Date(endDate);
      }

      if (dateFilterType === 'DUE_DATE') {
        where.installments = {
          some: {
            dueDate: {
              ...(start ? { gte: start } : {}),
              ...(end ? { lte: end } : {}),
            },
          },
        };
      } else if (dateFilterType === 'PAYMENT_DATE') {
        where.payments = {
          some: {
            paidAt: {
              ...(start ? { gte: start } : {}),
              ...(end ? { lte: end } : {}),
            },
            isReversed: false,
          },
        };
      } else if (dateFilterType === 'COMMISSION_DATE') {
        where.commissions = {
          some: {
            paidAt: {
              ...(start ? { gte: start } : {}),
              ...(end ? { lte: end } : {}),
            },
          },
        };
      }
    }

    const agreements = await prisma.creditAgreement.findMany({
      where,
      include: {
        company: {
          select: { name: true, tradeName: true },
        },
        client: {
          select: {
            id: true,
            name: true,
            sequenceNumber: true,
            visibleCode: true,
            city: true,
            phone1: true,
            phone2: true,
          },
        },
        seller: {
          select: { id: true, name: true },
        },
        installments: {
          orderBy: { installmentNumber: 'asc' },
          include: {
            asaasCharge: true,
          },
        },
        payments: {
          where: { isReversed: false },
          orderBy: { paidAt: 'desc' },
          take: 1,
        },
      },
      orderBy: { createdAt: 'desc' },
      take: Math.min(Math.max(Number(req.query.limit) || 500, 1), 1500),
      ...(Number(req.query.skip) > 0 ? { skip: Math.floor(Number(req.query.skip)) } : {}),
    });

    const now = new Date();
    const companyIdsForCfg = Array.from(
      new Set(
        [companyId, ...agreements.map((a) => a.companyId)].filter(
          (id): id is string => Boolean(id)
        )
      )
    );
    const opCfgByCompany = new Map<string, Awaited<ReturnType<typeof getCompanyOperationalConfig>>>();
    await Promise.all(
      companyIdsForCfg.map(async (cid) => {
        opCfgByCompany.set(cid, await getCompanyOperationalConfig(cid));
      })
    );

    const formatted = agreements.map((a) => {
      const pendingInsts = a.installments.filter((i) => i.status === 'PENDING' || i.status === 'PARTIALLY_PAID' || i.status === 'OVERDUE');
      const nextPending = pendingInsts[0];
      const opCfg = opCfgByCompany.get(a.companyId);
      const daysToCollectionQueue = opCfg?.creditDaysToCollectionQueue ?? 5;
      const daysToSerasaEligible = opCfg?.creditDaysToSerasaEligible ?? 30;
      const lateFinePercent = opCfg?.creditLateFinePercent ?? 2.0;
      const lateInterestMonthlyPercent = opCfg?.creditLateInterestMonthlyPercent ?? 2.0;

      let overdueCount = 0;
      let oldestOverdueDate: Date | null = null;
      let overduePrincipalCents = 0;
      let estimatedFineCents = 0;
      let estimatedInterestCents = 0;

      for (const inst of pendingInsts) {
        const dueDateObj = new Date(inst.dueDate);
        if (dueDateObj < now) {
          overdueCount++;
          const unpaidInstCents = Math.max(0, inst.amountCents - inst.paidCents);
          overduePrincipalCents += unpaidInstCents;
          const instDaysOverdue = Math.max(0, Math.floor((now.getTime() - dueDateObj.getTime()) / (1000 * 3600 * 24)));
          estimatedFineCents += Math.round(unpaidInstCents * (lateFinePercent / 100));
          estimatedInterestCents += Math.round(
            unpaidInstCents * (lateInterestMonthlyPercent / 100) * (instDaysOverdue / 30)
          );
          if (!oldestOverdueDate || dueDateObj < oldestOverdueDate) {
            oldestOverdueDate = dueDateObj;
          }
        }
      }

      const daysOverdue = oldestOverdueDate
        ? Math.floor((now.getTime() - oldestOverdueDate.getTime()) / (1000 * 3600 * 24))
        : 0;

      const inCollectionQueue =
        (a.status === 'ACTIVE' || a.status === 'RENEGOTIATED') &&
        overduePrincipalCents > 0 &&
        daysOverdue >= daysToCollectionQueue;
      const serasaEligibleByDays =
        (a.status === 'ACTIVE' || a.status === 'RENEGOTIATED') &&
        overduePrincipalCents > 0 &&
        daysOverdue >= daysToSerasaEligible;
      const estimatedLateChargesCents = estimatedFineCents + estimatedInterestCents;
      const estimatedUpdatedOverdueBalanceCents = overduePrincipalCents + estimatedLateChargesCents;

      const daysUntilNext = nextPending
        ? Math.ceil((new Date(nextPending.dueDate).getTime() - now.getTime()) / (1000 * 3600 * 24))
        : null;

      return {
        id: a.id,
        saleId: a.saleId,
        companyName: resolveCompanyDisplayName((a as any).company, 'Nossa Equipe'),
        buyerName: a.buyerName,
        buyerCpf: a.buyerCpf,
        city: a.city,
        state: a.state,
        clientCode: a.client?.visibleCode || a.client?.sequenceNumber || '---',
        sellerId: a.sellerId,
        sellerName: a.seller?.name || 'Vendedor',
        totalSale: Number((a.totalSaleCents / 100).toFixed(2)),
        downPayment: Number((a.downPaymentCents / 100).toFixed(2)),
        financedPrincipal: Number((a.financedPrincipalCents / 100).toFixed(2)),
        remainingPrincipal: Number((a.remainingPrincipalCents / 100).toFixed(2)),
        paidPrincipal: Number((a.paidPrincipalCents / 100).toFixed(2)),
        remainingCharges: Number(((a.remainingChargesCents || 0) / 100).toFixed(2)),
        remainingChargesCents: a.remainingChargesCents || 0,
        renegotiationCharges: Number(((a.renegotiationChargesCents || 0) / 100).toFixed(2)),
        renegotiationChargesCents: a.renegotiationChargesCents || 0,
        installmentsCount: a.installmentsCount,
        periodicity: a.periodicity,
        firstDueDate: a.firstDueDate,
        status: a.status,
        signedAgreementUrl: a.signedAgreementUrl,
        nextDueDate: nextPending?.dueDate || null,
        nextInstallmentAmount: nextPending ? Number(((nextPending.amountCents - nextPending.paidCents) / 100).toFixed(2)) : 0,
        lastPaymentDate: a.payments[0]?.paidAt || null,
        overdueCount,
        daysOverdue,
        daysUntilNext,
        inCollectionQueue,
        serasaEligibleByDays,
        daysToCollectionQueue,
        daysToSerasaEligible,
        lateFinePercent,
        lateInterestMonthlyPercent,
        lateFineCents: estimatedFineCents,
        lateInterestCents: estimatedInterestCents,
        estimatedLateChargesCents,
        estimatedUpdatedOverdueBalanceCents,
        installments: a.installments.map((inst) => ({
          id: inst.id,
          installmentNumber: inst.installmentNumber,
          dueDate: inst.dueDate,
          amount: Number((inst.amountCents / 100).toFixed(2)),
          amountCents: inst.amountCents,
          principalCents: inst.principalCents ?? Math.max(0, inst.amountCents - (inst.chargesCents || 0)),
          chargesCents: inst.chargesCents || 0,
          paidChargesCents: inst.paidChargesCents || 0,
          paid: Number((inst.paidCents / 100).toFixed(2)),
          remaining: Number(((inst.amountCents - inst.paidCents) / 100).toFixed(2)),
          status: inst.status,
          paidAt: inst.paidAt,
          isOverdue: (inst.status !== 'PAID' && inst.status !== 'RENEGOTIATED') && new Date(inst.dueDate) < now,
          asaasCharge: inst.asaasCharge ? {
            id: inst.asaasCharge.id,
            externalId: inst.asaasCharge.externalId,
            asaasPaymentId: inst.asaasCharge.externalId,
            status: inst.asaasCharge.status,
            identificationField: inst.asaasCharge.identificationField,
            bankSlipUrl: inst.asaasCharge.bankSlipUrl,
            invoiceUrl: inst.asaasCharge.invoiceUrl,
            pixQrCode: inst.asaasCharge.pixQrCodeUrl,
            pixQrCodeUrl: inst.asaasCharge.pixQrCodeUrl,
            pixPayload: inst.asaasCharge.pixPayload,
            settledAt: inst.asaasCharge.settledAt,
          } : null,
        })),
      };
    });

    const finalAgreements =
      status === 'COLLECTION_QUEUE'
        ? formatted.filter((a) => a.inCollectionQueue)
        : formatted;

    res.json(finalAgreements);
  } catch (error: any) {
    console.error('Error listing credit agreements:', error);
    res.status(500).json({ error: error.message || 'Erro ao listar contratos de crediário' });
  }
});

/**
 * GET /api/credit/agreements/:id
 * Detalhes de um contrato específico (com autorização estrita por perfil)
 */
router.get('/agreements/:id', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const id = req.params.id as string;
    const companyId = req.user?.companyId;
    if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }
    const isAdmin = isUserAdmin(req);
    const existing = await prisma.creditAgreement.findFirst({
      where: {
        id,
        ...(companyId ? { companyId } : {}),
      },
      include: {
        company: { select: { name: true, tradeName: true } },
        client: true,
        seller: { select: { id: true, name: true, phone: true } },
        installments: {
          orderBy: { installmentNumber: 'asc' },
          include: { asaasCharge: true },
        },
        payments: {
          orderBy: { paidAt: 'desc' },
          include: {
            receiver: { select: { id: true, name: true } },
            reversedBy: { select: { id: true, name: true } },
            allocations: {
              include: { installment: true },
            },
          },
        },
        commissions: {
          orderBy: { createdAt: 'desc' },
          include: { seller: { select: { id: true, name: true } } },
        },
        commissionAdjustments: {
          orderBy: { createdAt: 'desc' },
        },
        renegotiations: {
          orderBy: { createdAt: 'desc' },
          include: { author: { select: { id: true, name: true } } },
        },
      },
    });

    if (!existing) {
      res.status(404).json({ error: 'Contrato de crediário não encontrado' });
      return;
    }

    if (!isAdmin && existing.sellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: você só pode acessar contratos da sua própria carteira' });
      return;
    }

    const opCfg = await getCompanyOperationalConfig(existing.companyId);
    const enrichedInstallments = existing.installments.map((inst) => ({
      ...inst,
      asaasPaymentId: inst.asaasCharge?.externalId || null,
      bankSlipUrl: inst.asaasCharge?.bankSlipUrl || null,
      invoiceUrl: inst.asaasCharge?.invoiceUrl || null,
      pixQrCode: inst.asaasCharge?.pixQrCodeUrl || null,
      pixPayload: inst.asaasCharge?.pixPayload || null,
      asaasCharge: inst.asaasCharge
        ? {
            ...inst.asaasCharge,
            asaasPaymentId: inst.asaasCharge.externalId,
            bankSlipUrl: inst.asaasCharge.bankSlipUrl,
            invoiceUrl: inst.asaasCharge.invoiceUrl,
            pixQrCode: inst.asaasCharge.pixQrCodeUrl,
            pixQrCodeUrl: inst.asaasCharge.pixQrCodeUrl,
            pixPayload: inst.asaasCharge.pixPayload,
            status: inst.asaasCharge.status,
          }
        : null,
    }));

    res.json({
      ...existing,
      companyName: resolveCompanyDisplayName((existing as any).company, 'Nossa Equipe'),
      daysToSerasaEligible: opCfg.creditDaysToSerasaEligible ?? 30,
      daysToCollectionQueue: opCfg.creditDaysToCollectionQueue ?? 5,
      installments: enrichedInstallments,
    });
  } catch (error: any) {
    console.error('Error getting credit agreement details:', error);
    res.status(500).json({ error: error.message || 'Erro ao buscar detalhes do contrato' });
  }
});

/**
 * POST /api/credit/agreements/:id/payments
 * Registrar recebimento / baixa parcial ou total do principal financiado
 * Com idempotência persistente, bloqueio pessimista e sincronização manual Asaas
 */
function buildCreditPaymentReplayResponse(existing: any) {
  const commissionRecord = Array.isArray(existing.commissions) ? existing.commissions[0] : null;
  const remainingPrincipalCents = existing.agreement?.remainingPrincipalCents ?? 0;
  const remainingChargesCents = existing.agreement?.remainingChargesCents ?? 0;
  const chargesPaidCents = existing.chargesPaidCents || 0;
  const principalPaidCents = existing.principalPaidCents ?? Math.max(0, existing.amountCents - chargesPaidCents);
  return {
    success: true,
    idempotentReplay: true,
    payment: existing,
    paymentId: existing.id,
    amount: Number((existing.amountCents / 100).toFixed(2)),
    amountCents: existing.amountCents,
    principalPaidCents,
    chargesPaidCents,
    remainingPrincipalCents,
    remainingPrincipal: Number((remainingPrincipalCents / 100).toFixed(2)),
    remainingChargesCents,
    remainingCharges: Number((remainingChargesCents / 100).toFixed(2)),
    isSettled: existing.agreement?.status === 'SETTLED',
    allocations: existing.allocations || [],
    allocationsCount: Array.isArray(existing.allocations) ? existing.allocations.length : 0,
    commissionGenerated: commissionRecord ? Number((commissionRecord.amountCents / 100).toFixed(2)) : 0,
    commission: commissionRecord || null,
    asaasSync: {
      attempted: false,
      synced: Boolean(existing.isAsaasSettled),
      status: 'IDEMPOTENT_REPLAY',
      message: 'Reenvio idempotente de baixa já registrada.',
    },
  };
}

function isConcurrencyConflictError(error: any): boolean {
  const msg = String(error?.message || '');
  return (
    error?.code === 'P2034' ||
    error?.code === '40001' ||
    error?.code === '40P01' ||
    error?.code === '55P03' ||
    error?.meta?.code === '40001' ||
    error?.meta?.code === '40P01' ||
    error?.meta?.code === '55P03' ||
    msg.includes('could not serialize access') ||
    msg.includes('serialization_failure') ||
    msg.includes('deadlock detected') ||
    msg.includes('Transaction failed due to a write conflict')
  );
}

router.post(['/agreements/:id/payments', '/agreements/:id/pay'], authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  const id = req.params.id as string;
  const companyId = req.user?.companyId;
  const rawIdempotencyKey =
    req.body?.idempotencyKey ??
    req.headers['idempotency-key'] ??
    req.headers['x-idempotency-key'];
  const normalizedIdempotencyKey = typeof rawIdempotencyKey === 'string' ? rawIdempotencyKey.trim() : '';

  try {
    const currentUserId = req.user?.id;
    const currentUserRole = req.user?.role || 'ADMIN';
    const isAdmin = isUserAdmin(req);

    if (!companyId || !currentUserId) {
      res.status(401).json({ error: 'Usuário ou empresa não identificado' });
      return;
    }

    if (!isAdmin) {
      res.status(403).json({
        error: 'Acesso negado: a carteira do vendedor é estritamente de consulta após a venda. Baixas manuais são restritas a gestores administrativos.',
      });
      return;
    }

    if (!normalizedIdempotencyKey) {
      res.status(400).json({
        error: 'Chave de idempotência (idempotencyKey) é obrigatória para registrar baixa de parcela.',
        code: 'IDEMPOTENCY_KEY_REQUIRED',
      });
      return;
    }

    const {
      amount,
      paymentMethod = 'CASH',
      destination = 'SELLER_HANDS',
      receiptUrl,
      notes,
    } = req.body;

    // 1. Idempotência preventiva persistente no banco
    const existingPreCheck = await prisma.creditPayment.findUnique({
      where: { idempotencyKey: normalizedIdempotencyKey },
      include: {
        allocations: true,
        agreement: { select: { id: true, remainingPrincipalCents: true, remainingChargesCents: true, status: true } },
        commissions: { where: { type: 'INSTALLMENT', isReversed: false }, take: 1 },
      },
    });
    if (existingPreCheck) {
      if (existingPreCheck.companyId !== companyId || existingPreCheck.agreementId !== id) {
        res.status(409).json({
          error: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
          code: 'IDEMPOTENCY_KEY_CONFLICT',
        });
        return;
      }
      res.status(200).json(buildCreditPaymentReplayResponse(existingPreCheck));
      return;
    }

    const parsedAmount = amount !== undefined ? Number(amount) : (req.body?.amountCents !== undefined ? Number(req.body.amountCents) / 100 : NaN);
    if (!Number.isFinite(parsedAmount) || parsedAmount <= 0) {
      res.status(400).json({ error: 'Valor de pagamento inválido. Deve ser maior que zero' });
      return;
    }

    const paymentAmountCents = Math.round(parsedAmount * 100);

    // 2. Transação serializável com bloqueio pessimista FOR UPDATE para evitar concorrência simultânea
    const result = await prisma.$transaction(async (tx) => {
      // Bloqueio pessimista do contrato no PostgreSQL
      await tx.$queryRaw`SELECT id FROM "CreditAgreement" WHERE id = ${id} FOR UPDATE`;

      const existingInsideTx = await tx.creditPayment.findUnique({
        where: { idempotencyKey: normalizedIdempotencyKey },
        include: {
          allocations: true,
          agreement: { select: { id: true, remainingPrincipalCents: true, remainingChargesCents: true, status: true } },
          commissions: { where: { type: 'INSTALLMENT', isReversed: false }, take: 1 },
        },
      });
      if (existingInsideTx) {
        if (existingInsideTx.companyId !== companyId || existingInsideTx.agreementId !== id) {
          throw {
            status: 409,
            code: 'IDEMPOTENCY_KEY_CONFLICT',
            message: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
          };
        }
        return {
          idempotentReplay: true as const,
          replayPayload: buildCreditPaymentReplayResponse(existingInsideTx),
          chargesToSyncInCash: [] as {
            installmentId: string;
            installmentNumber: number;
            chargeId: string;
            amountCents: number;
            residualCents: number;
            paymentDateIso: string;
          }[],
        };
      }

      const existing = await tx.creditAgreement.findFirst({
        where: {
          id,
          ...(companyId ? { companyId } : {}),
        },
        include: {
          installments: {
            where: {
              status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
            },
            orderBy: { installmentNumber: 'asc' },
            include: { asaasCharge: true },
          },
        },
      });

      if (!existing) {
        throw { status: 404, message: 'Contrato não encontrado' };
      }

      if (!isAdmin && existing.sellerId !== currentUserId) {
        throw { status: 403, message: 'Acesso negado: você só pode registrar recebimentos da sua própria carteira' };
      }

      const agreement = existing;
      const currentRemainingChargesCents = agreement.remainingChargesCents || 0;
      const totalCollectibleDueCents = agreement.remainingPrincipalCents + currentRemainingChargesCents;

      if (agreement.status === 'SETTLED' || totalCollectibleDueCents <= 0) {
        throw { status: 400, message: 'Este contrato já foi totalmente quitado.' };
      }

      if (paymentAmountCents > totalCollectibleDueCents) {
        throw {
          status: 400,
          message: `Valor informado (R$ ${(paymentAmountCents / 100).toFixed(2)}) excede o saldo devedor remanescente (R$ ${(totalCollectibleDueCents / 100).toFixed(2)}).`,
        };
      }

      // Validação multi-tenant e de vínculo de installmentId opcional antes de criar o pagamento
      const rawTargetInstallmentId =
        typeof req.body?.installmentId === 'string' ? req.body.installmentId.trim() : '';
      if (rawTargetInstallmentId) {
        const targetInstRecord = await tx.creditInstallment.findUnique({
          where: { id: rawTargetInstallmentId },
          include: {
            agreement: { select: { id: true, companyId: true } },
          },
        });
        if (!targetInstRecord) {
          throw {
            status: 404,
            code: 'INSTALLMENT_NOT_FOUND',
            message: 'Parcela selecionada não encontrada.',
          };
        }
        if (targetInstRecord.agreement.companyId !== companyId) {
          throw {
            status: 403,
            code: 'CROSS_TENANT_INSTALLMENT',
            message: 'Isolamento multi-tenant: parcela pertence a outra empresa.',
          };
        }
        if (targetInstRecord.agreementId !== agreement.id) {
          throw {
            status: 400,
            code: 'INSTALLMENT_AGREEMENT_MISMATCH',
            message: 'A parcela informada não pertence a este contrato.',
          };
        }
        const targetUnpaid = targetInstRecord.amountCents - targetInstRecord.paidCents;
        if (
          targetInstRecord.status === 'PAID' ||
          targetInstRecord.status === 'RENEGOTIATED' ||
          targetUnpaid <= 0
        ) {
          throw {
            status: 400,
            code: 'INSTALLMENT_NOT_OPEN',
            message: 'A parcela selecionada já se encontra quitada ou renegociada.',
          };
        }
      }

      // 3. Criar registro do pagamento
      const effectiveReceiverId = destination === 'SELLER_HANDS' ? agreement.sellerId : currentUserId;
      const paymentDate = req.body?.paidAt ? new Date(req.body.paidAt) : new Date();
      let payment = await tx.creditPayment.create({
        data: {
          agreementId: agreement.id,
          companyId,
          amountCents: paymentAmountCents,
          paymentMethod,
          receivedByRole: destination === 'SELLER_HANDS' ? 'SELLER' : currentUserRole,
          receiverUserId: effectiveReceiverId,
          destination,
          paidAt: paymentDate,
          receiptUrl,
          notes,
          idempotencyKey: normalizedIdempotencyKey,
        },
      });

      // 4. Alocação: se o usuário especificou uma parcela alvo, prioriza exatamente ela; caso contrário FIFO
      const targetInstallmentId = rawTargetInstallmentId || undefined;
      const sortedInstallments = [...agreement.installments];
      if (targetInstallmentId) {
        sortedInstallments.sort((a, b) => {
          if (a.id === targetInstallmentId) return -1;
          if (b.id === targetInstallmentId) return 1;
          return a.installmentNumber - b.installmentNumber;
        });
      }

      let remainingToAllocate = paymentAmountCents;
      let totalPrincipalAllocatedCents = 0;
      let totalChargesAllocatedCents = 0;
      const allocationsCreated: any[] = [];
      const updatedInstallmentIds: string[] = [];
      const chargesToSyncInCash: {
        installmentId: string;
        installmentNumber: number;
        chargeId: string;
        amountCents: number;
        residualCents: number;
        paymentDateIso: string;
      }[] = [];

      for (const inst of sortedInstallments) {
        if (remainingToAllocate <= 0) break;

        const installmentUnpaidCents = inst.amountCents - inst.paidCents;
        if (installmentUnpaidCents <= 0) continue;

        const allocatedCents = Math.min(remainingToAllocate, installmentUnpaidCents);
        const instChargesTotal = inst.chargesCents || 0;
        const instPrincipalTotal = inst.principalCents ?? Math.max(0, inst.amountCents - instChargesTotal);
        const instRemainingCharges = Math.max(0, instChargesTotal - (inst.paidChargesCents || 0));
        const instPaidPrincipalBefore = Math.max(0, inst.paidCents - (inst.paidChargesCents || 0));
        const instRemainingPrincipal = Math.max(0, instPrincipalTotal - instPaidPrincipalBefore);

        let chargesAllocated = 0;
        if (instRemainingCharges > 0) {
          if (allocatedCents >= installmentUnpaidCents) {
            chargesAllocated = Math.min(allocatedCents, instRemainingCharges);
          } else {
            chargesAllocated = Math.min(
              instRemainingCharges,
              allocatedCents,
              Math.round((allocatedCents * instRemainingCharges) / installmentUnpaidCents)
            );
          }
          if (allocatedCents - chargesAllocated > instRemainingPrincipal) {
            chargesAllocated = Math.min(instRemainingCharges, allocatedCents - instRemainingPrincipal);
          }
        }
        const principalAllocated = allocatedCents - chargesAllocated;

        const newPaidCents = inst.paidCents + allocatedCents;
        const newPaidChargesCents = (inst.paidChargesCents || 0) + chargesAllocated;
        const isFullyPaid = newPaidCents >= inst.amountCents;

        const alloc = await tx.creditPaymentAllocation.create({
          data: {
            paymentId: payment.id,
            installmentId: inst.id,
            allocatedCents,
            principalAllocatedCents: principalAllocated,
            chargesAllocatedCents: chargesAllocated,
          },
        });
        allocationsCreated.push(alloc);
        totalPrincipalAllocatedCents += principalAllocated;
        totalChargesAllocatedCents += chargesAllocated;

        await tx.creditInstallment.update({
          where: { id: inst.id },
          data: {
            paidCents: newPaidCents,
            paidChargesCents: newPaidChargesCents,
            status: isFullyPaid ? 'PAID' : 'PARTIALLY_PAID',
            paidAt: isFullyPaid ? paymentDate : undefined,
          },
        });
        updatedInstallmentIds.push(inst.id);

        if (
          inst.asaasCharge &&
          inst.asaasCharge.status !== 'RECEIVED' &&
          inst.asaasCharge.status !== 'RECEIVED_IN_CASH' &&
          inst.asaasCharge.status !== 'REFUNDED' &&
          inst.asaasCharge.status !== 'DELETED'
        ) {
          chargesToSyncInCash.push({
            installmentId: inst.id,
            installmentNumber: inst.installmentNumber,
            chargeId: inst.asaasCharge.externalId,
            amountCents: allocatedCents,
            residualCents: inst.amountCents - newPaidCents,
            paymentDateIso: paymentDate.toISOString().split('T')[0],
          });
        }

        remainingToAllocate -= allocatedCents;
      }

      if (remainingToAllocate > 0) {
        const residualPrincipal = Math.min(remainingToAllocate, Math.max(0, agreement.remainingPrincipalCents - totalPrincipalAllocatedCents));
        totalPrincipalAllocatedCents += residualPrincipal;
        totalChargesAllocatedCents += (remainingToAllocate - residualPrincipal);
      }

      payment = await tx.creditPayment.update({
        where: { id: payment.id },
        data: {
          principalPaidCents: totalPrincipalAllocatedCents,
          chargesPaidCents: totalChargesAllocatedCents,
        },
      });

      // 5. Atualizar saldo do contrato (principal separado de encargos de renegociação)
      const newRemainingCents = Math.max(0, agreement.remainingPrincipalCents - totalPrincipalAllocatedCents);
      const newPaidPrincipalCents = agreement.paidPrincipalCents + totalPrincipalAllocatedCents;
      const newRemainingChargesCents = Math.max(0, currentRemainingChargesCents - totalChargesAllocatedCents);
      const isSettled = newRemainingCents <= 0 && newRemainingChargesCents <= 0;

      await tx.creditAgreement.update({
        where: { id: agreement.id },
        data: {
          remainingPrincipalCents: newRemainingCents,
          paidPrincipalCents: newPaidPrincipalCents,
          remainingChargesCents: newRemainingChargesCents,
          status: isSettled ? 'SETTLED' : agreement.status,
        },
      });

      // 6. Gerar comissão de 10% exclusivamente sobre o PRINCIPAL efetivamente pago (nunca sobre encargos/mora)
      const commissionCents = Math.round(totalPrincipalAllocatedCents * agreement.installmentCommissionRate);
      let createdCommission: any = null;

      if (commissionCents > 0) {
        createdCommission = await tx.creditCommission.create({
          data: {
            agreementId: agreement.id,
            paymentId: payment.id,
            sellerId: agreement.sellerId,
            companyId,
            amountCents: commissionCents,
            status: 'RELEASED',
            type: 'INSTALLMENT',
            createdAt: paymentDate,
          },
        });
      }

      await recordOperationalAuditEvent(
        {
          companyId,
          category: 'PAYMENT',
          action: 'CREDIT_INSTALLMENT_PAYMENT_RECEIVED',
          entityType: 'CREDIT_PAYMENT',
          entityReference: `CRD-${String(agreement.id).slice(0, 8).toUpperCase()}`,
          entityId: payment.id,
          previousValues: {
            remainingPrincipalCents: agreement.remainingPrincipalCents,
            remainingChargesCents: currentRemainingChargesCents,
            buyerCpf: agreement.buyerCpf,
          },
          newValues: {
            amountCents: paymentAmountCents,
            principalPaidCents: totalPrincipalAllocatedCents,
            chargesPaidCents: totalChargesAllocatedCents,
            paymentMethod,
            remainingPrincipalCents: newRemainingCents,
            remainingChargesCents: newRemainingChargesCents,
            lumoraAdditionalFeeCents: 0,
            buyerCpf: agreement.buyerCpf,
          },
          reason: notes ? String(notes).trim() : `Amortização de parcela (${paymentMethod})`,
          authorUserId: currentUserId,
          authorName: req.user?.name || 'Operador',
          authorRole: currentUserRole,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        },
        tx
      );

      // 7. Auditoria na timeline do cliente
      await tx.clientTimeline.create({
        data: {
          clientId: agreement.clientId,
          previousStatus: 'EM_ABERTO',
          newStatus: isSettled ? 'QUITADO' : 'PARCIALMENTE_PAGO',
          authorId: currentUserId,
          authorRole: currentUserRole,
          action: 'CREDIT_PAYMENT_RECEIVED',
          reason: `Baixa de R$ ${(paymentAmountCents / 100).toFixed(2)} via ${paymentMethod} (${destination}). Principal restante: R$ ${(newRemainingCents / 100).toFixed(2)}`,
        },
      });

      return {
        idempotentReplay: false as const,
        payment,
        allocations: allocationsCreated,
        principalPaidCents: totalPrincipalAllocatedCents,
        chargesPaidCents: totalChargesAllocatedCents,
        remainingPrincipalCents: newRemainingCents,
        remainingChargesCents: newRemainingChargesCents,
        isSettled,
        commission: createdCommission,
        chargesToSyncInCash,
      };
    }, {
      isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
      timeout: 20000,
      maxWait: 10000,
    });

    if (result.idempotentReplay) {
      res.status(200).json(result.replayPayload);
      return;
    }

    // 8. Sincronização automática não-bloqueante com o Asaas (receiveInCash / atualização residual)
    let asaasSync: {
      attempted: boolean;
      synced: boolean;
      status: string;
      message: string;
    } = {
      attempted: false,
      synced: false,
      status: 'NO_ASAAS_CHARGE',
      message: 'Parcela sem cobrança Asaas em aberto; baixa registrada localmente.',
    };

    if (result.chargesToSyncInCash.length > 0) {
      const hasLocalTestOverride =
        process.env.NODE_ENV === 'test' &&
        Boolean(
          process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE &&
            /^http:\/\/(127\.0\.0\.1|localhost):\d+\/v3\/?$/.test(
              process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE.trim()
            )
        );
      const isSimMode =
        (process.env.EXTERNAL_SERVICES_DISABLED === 'true' || process.env.NODE_ENV === 'test') &&
        !hasLocalTestOverride;

      let syncedCount = 0;
      let attemptedCount = 0;
      let lastStatus = 'ASAAS_DISABLED';
      let lastErrorMsg: string | null = null;

      for (const c of result.chargesToSyncInCash) {
        const chargeCfg = await getCompanyAsaasConfigForExistingCharge(companyId, c.chargeId);
        const canCallAsaas =
          chargeCfg.mode !== 'DISABLED' &&
          (Boolean(chargeCfg.apiKey && chargeCfg.apiKey.trim()) || isSimMode);

        if (!canCallAsaas) {
          continue;
        }

        attemptedCount++;
        try {
          if (c.residualCents === 0) {
            const valueReais = Number((c.amountCents / 100.0).toFixed(2));
            await notifyAsaasReceiveInCash(
              companyId,
              c.chargeId,
              c.paymentDateIso,
              valueReais
            );
            await prisma.asaasCharge.update({
              where: { externalId: c.chargeId },
              data: {
                isManualPaymentSync: true,
                status: 'RECEIVED_IN_CASH',
                settledAt: new Date(),
              },
            });
            syncedCount++;
            lastStatus = 'RECEIVED_IN_CASH';
            await recordOperationalAuditEvent({
              companyId,
              category: 'PAYMENT',
              action: 'ASAAS_RECEIVE_IN_CASH_SYNCED',
              entityType: 'CREDIT_PAYMENT',
              entityReference: `CRD-${String(id).slice(0, 8).toUpperCase()}`,
              entityId: result.payment.id,
              previousValues: { chargeId: c.chargeId },
              newValues: {
                chargeId: c.chargeId,
                installmentId: c.installmentId,
                installmentNumber: c.installmentNumber,
                status: 'RECEIVED_IN_CASH',
                value: valueReais,
                paymentDate: c.paymentDateIso,
              },
              reason: `Baixa manual sincronizada no Asaas via receiveInCash (Parcela #${c.installmentNumber})`,
              authorUserId: currentUserId,
              authorName: req.user?.name || 'Administrador',
              authorRole: currentUserRole,
              ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
            }).catch((auditErr) =>
              console.warn('[Asaas Sync] Aviso ao gravar auditoria de sucesso:', auditErr)
            );
          } else {
            const remainingValue = Number((c.residualCents / 100.0).toFixed(2));
            await updateAsaasPayment(companyId, c.chargeId, { value: remainingValue });
            await prisma.asaasCharge.update({
              where: { externalId: c.chargeId },
              data: {
                nominalValueCents: c.residualCents,
                isManualPaymentSync: true,
              },
            });
            syncedCount++;
            lastStatus = 'UPDATED_RESIDUAL';
            await recordOperationalAuditEvent({
              companyId,
              category: 'PAYMENT',
              action: 'ASAAS_PARTIAL_PAYMENT_SYNCED',
              entityType: 'CREDIT_PAYMENT',
              entityReference: `CRD-${String(id).slice(0, 8).toUpperCase()}`,
              entityId: result.payment.id,
              previousValues: { chargeId: c.chargeId },
              newValues: {
                chargeId: c.chargeId,
                installmentId: c.installmentId,
                residualValue: remainingValue,
              },
              reason: `Atualização de saldo residual no Asaas (Parcela #${c.installmentNumber})`,
              authorUserId: currentUserId,
              authorName: req.user?.name || 'Administrador',
              authorRole: currentUserRole,
              ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
            }).catch(() => {});
          }
        } catch (err: any) {
          lastErrorMsg = err?.message || String(err);
          lastStatus = 'SYNC_FAILED';
          console.warn(`[Asaas Sync] Aviso ao sincronizar parcela ${c.chargeId}:`, err);
          await recordOperationalAuditEvent({
            companyId,
            category: 'PAYMENT',
            action: 'ASAAS_RECEIVE_IN_CASH_FAILED',
            entityType: 'CREDIT_PAYMENT',
            entityReference: `CRD-${String(id).slice(0, 8).toUpperCase()}`,
            entityId: result.payment.id,
            previousValues: { chargeId: c.chargeId },
            newValues: {
              chargeId: c.chargeId,
              installmentId: c.installmentId,
              installmentNumber: c.installmentNumber,
              error: lastErrorMsg,
            },
            reason: `Baixa local mantida; falha temporária ao sincronizar receiveInCash no Asaas: ${lastErrorMsg}`,
            authorUserId: currentUserId,
            authorName: req.user?.name || 'Administrador',
            authorRole: currentUserRole,
            ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
          }).catch(() => {});
        }
      }

      if (attemptedCount === 0) {
        asaasSync = {
          attempted: false,
          synced: false,
          status: 'ASAAS_DISABLED',
          message: 'Baixa registrada localmente (chave Asaas inativa para sincronização automática).',
        };
      } else if (syncedCount === attemptedCount) {
        asaasSync = {
          attempted: true,
          synced: true,
          status: lastStatus,
          message:
            lastStatus === 'RECEIVED_IN_CASH'
              ? 'Baixa concluída no Lumora e sincronizada automaticamente no Asaas (RECEIVED_IN_CASH).'
              : 'Baixa parcial concluída e saldo residual atualizado no Asaas.',
        };
      } else {
        asaasSync = {
          attempted: true,
          synced: false,
          status: 'SYNC_FAILED',
          message: `Baixa concluída localmente, mas o Asaas não confirmou a sincronização agora (${lastErrorMsg || 'indisponível'}).`,
        };
      }
    }

    let serasaAutoRemoval: any = null;
    if (result.isSettled) {
      try {
        serasaAutoRemoval = await triggerAutoSerasaRemovalOnDebtChange({
          companyId,
          agreementId: id,
          triggerType: 'SETTLEMENT',
          actorUserId: req.user?.id || null,
          actorName: req.user?.name || 'Admin/Sistema',
          reason: 'Quitação integral de saldo no crediário — exclusão Serasa (Súmula 548 STJ).',
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        });
      } catch (serasaErr) {
        console.warn('[Credit Payment] Aviso ao disparar baixa automática Serasa:', serasaErr);
      }
    }

    res.status(201).json({
      success: true,
      payment: result.payment,
      paymentId: result.payment.id,
      amount: parsedAmount,
      amountCents: paymentAmountCents,
      principalPaidCents: result.principalPaidCents,
      chargesPaidCents: result.chargesPaidCents,
      remainingPrincipalCents: result.remainingPrincipalCents,
      remainingPrincipal: Number((result.remainingPrincipalCents / 100).toFixed(2)),
      remainingChargesCents: result.remainingChargesCents,
      remainingCharges: Number((result.remainingChargesCents / 100).toFixed(2)),
      isSettled: result.isSettled,
      allocations: result.allocations,
      allocationsCount: result.allocations.length,
      commissionGenerated: result.commission ? Number((result.commission.amountCents / 100).toFixed(2)) : 0,
      commission: result.commission || null,
      asaasSync,
      ...(serasaAutoRemoval ? { serasaAutoRemoval } : {}),
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({
        error: error.message,
        ...(error.code ? { code: error.code } : {}),
      });
      return;
    }

    const isP2002Idempotency =
      error?.code === 'P2002' &&
      (String(error?.message).includes('idempotencyKey') || error?.meta?.target?.includes('idempotencyKey'));

    if (isP2002Idempotency || isConcurrencyConflictError(error)) {
      if (normalizedIdempotencyKey) {
        const existingConcurrent = await prisma.creditPayment.findUnique({
          where: { idempotencyKey: normalizedIdempotencyKey },
          include: {
            allocations: true,
            agreement: { select: { id: true, remainingPrincipalCents: true, remainingChargesCents: true, status: true } },
            commissions: { where: { type: 'INSTALLMENT', isReversed: false }, take: 1 },
          },
        });
        if (existingConcurrent) {
          if (existingConcurrent.companyId !== companyId || existingConcurrent.agreementId !== id) {
            res.status(409).json({
              error: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
              code: 'IDEMPOTENCY_KEY_CONFLICT',
            });
            return;
          }
          res.status(200).json(buildCreditPaymentReplayResponse(existingConcurrent));
          return;
        }
      }

      res.status(409).json({
        error: isP2002Idempotency
          ? 'Operação já processada com esta chave de idempotência.'
          : 'Conflito de concorrência ao processar baixa simultânea neste contrato. Atualize os dados e tente novamente.',
        code: isP2002Idempotency ? 'IDEMPOTENCY_KEY_CONFLICT' : 'CONCURRENCY_CONFLICT',
      });
      return;
    }

    console.error('Error registering credit payment:', error);
    res.status(500).json({ error: error.message || 'Erro ao registrar pagamento de crediário' });
  }
});

/**
 * POST /api/credit/agreements/:id/payments/batch
 * Baixa em lote de múltiplas parcelas selecionadas (1, N ou todas abertas),
 * com transação atômica, comissão sobre valor pago (Caixa Real) e sincronização Asaas (receiveInCash).
 */
router.post('/agreements/:id/payments/batch', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  const agreementId = req.params.id as string;
  const requesterCompanyId = req.user?.companyId;
  const currentUserId = req.user?.id;
  const currentUserRole = String(req.user?.role || '').toUpperCase();

  if (!currentUserId) {
    res.status(401).json({ error: 'Usuário não identificado.' });
    return;
  }

  if (!isStrictCreditAdmin(req)) {
    res.status(403).json({
      error: 'Acesso negado: baixa em lote é restrita a ADMIN, COMPANY_ADMIN e SUPER_ADMIN.',
    });
    return;
  }

  if (!requesterCompanyId && currentUserRole !== 'SUPER_ADMIN') {
    res.status(403).json({ error: 'Empresa não identificada.' });
    return;
  }

  const rawIdempotencyKey =
    req.body?.idempotencyKey ??
    req.headers['idempotency-key'] ??
    req.headers['x-idempotency-key'];
  const explicitIdempotencyKey =
    typeof rawIdempotencyKey === 'string' && rawIdempotencyKey.trim()
      ? rawIdempotencyKey.trim()
      : '';
  const effectiveIdempotencyKey =
    explicitIdempotencyKey || `batch_${agreementId}_${Date.now()}_${randomUUID().slice(0, 8)}`;

  try {
    const rawIds = req.body?.installmentIds;
    if (!Array.isArray(rawIds) || rawIds.length === 0) {
      res.status(400).json({
        error: 'Informe installmentIds com ao menos uma parcela aberta para baixa em lote.',
      });
      return;
    }

    const installmentIds = Array.from(
      new Set(rawIds.map((v: unknown) => String(v || '').trim()).filter(Boolean))
    );
    if (installmentIds.length === 0) {
      res.status(400).json({ error: 'Lista de parcelas selecionadas está vazia.' });
      return;
    }

    const paymentMethod = String(req.body?.paymentMethod || 'CASH').trim().toUpperCase();
    const destination =
      req.body?.destination === 'SELLER_HANDS' ? 'SELLER_HANDS' : 'COMPANY_ACCOUNT';
    const rawNotes = req.body?.notes ?? req.body?.observation ?? '';
    const notes = typeof rawNotes === 'string' && rawNotes.trim() ? rawNotes.trim() : null;
    const receiptUrl =
      typeof req.body?.receiptUrl === 'string' && req.body.receiptUrl.trim()
        ? req.body.receiptUrl.trim()
        : null;

    let paymentDate = new Date();
    if (req.body?.paidAt) {
      const parsedDate = new Date(String(req.body.paidAt));
      if (Number.isNaN(parsedDate.getTime())) {
        res.status(400).json({ error: 'Data de pagamento inválida.' });
        return;
      }
      paymentDate = parsedDate;
    }

    const preAgreement = await prisma.creditAgreement.findUnique({
      where: { id: agreementId },
      select: { id: true, companyId: true },
    });
    if (!preAgreement) {
      res.status(404).json({ error: 'Contrato de crediário não encontrado.' });
      return;
    }
    if (currentUserRole !== 'SUPER_ADMIN' && preAgreement.companyId !== requesterCompanyId) {
      res.status(403).json({
        error: 'Isolamento multi-tenant: proibido realizar baixa em contrato de outra empresa.',
      });
      return;
    }

    const agreementCompanyId = preAgreement.companyId;

    if (explicitIdempotencyKey) {
      const replayCheck = await prisma.creditPayment.findUnique({
        where: { idempotencyKey: explicitIdempotencyKey },
        include: {
          allocations: true,
          agreement: { select: { id: true, remainingPrincipalCents: true, remainingChargesCents: true, status: true } },
          commissions: { where: { type: 'INSTALLMENT', isReversed: false } },
        },
      });
      if (replayCheck) {
        if (replayCheck.companyId !== agreementCompanyId || replayCheck.agreementId !== agreementId) {
          res.status(409).json({
            error: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
            code: 'IDEMPOTENCY_KEY_CONFLICT',
          });
          return;
        }
        res.status(200).json(buildCreditPaymentReplayResponse(replayCheck));
        return;
      }
    }

    const opCfg = await getCompanyOperationalConfig(agreementCompanyId);

    const txOut = await prisma.$transaction(
      async (tx) => {
        await tx.$queryRaw`SELECT id FROM "CreditAgreement" WHERE id = ${agreementId} FOR UPDATE`;

        const agreement = await tx.creditAgreement.findUnique({
          where: { id: agreementId },
          include: {
            installments: {
              orderBy: { installmentNumber: 'asc' },
              include: { asaasCharge: true },
            },
          },
        });
        if (!agreement) {
          throw { status: 404, message: 'Contrato de crediário não encontrado.' };
        }

        const instById = new Map(agreement.installments.map((i) => [i.id, i]));
        const selectedInstallments: typeof agreement.installments = [];

        for (const reqInstId of installmentIds) {
          const found = instById.get(reqInstId);
          if (!found) {
            const elsewhere = await tx.creditInstallment.findUnique({
              where: { id: reqInstId },
              include: { agreement: { select: { companyId: true } } },
            });
            if (!elsewhere) {
              throw {
                status: 404,
                code: 'INSTALLMENT_NOT_FOUND',
                message: `Parcela ${reqInstId} não encontrada.`,
              };
            }
            if (currentUserRole !== 'SUPER_ADMIN' && elsewhere.agreement.companyId !== requesterCompanyId) {
              throw {
                status: 403,
                code: 'CROSS_TENANT_INSTALLMENT',
                message: 'Isolamento multi-tenant: parcela pertence a outra empresa.',
              };
            }
            throw {
              status: 400,
              code: 'INSTALLMENT_AGREEMENT_MISMATCH',
              message: `Parcela ${reqInstId} não pertence a este contrato.`,
            };
          }

          const unpaidCents = found.amountCents - found.paidCents;
          if (
            found.status === 'PAID' ||
            found.status === 'RENEGOTIATED' ||
            unpaidCents <= 0
          ) {
            throw {
              status: 400,
              code: 'INSTALLMENT_NOT_OPEN',
              message: `A Parcela #${found.installmentNumber} já está quitada ou renegociada e não pode entrar na baixa em lote.`,
            };
          }
          selectedInstallments.push(found);
        }

        selectedInstallments.sort((a, b) => a.installmentNumber - b.installmentNumber);

        let totalBatchCents = 0;
        let totalPrincipalAllocatedCents = 0;
        let totalChargesAllocatedCents = 0;
        const perInstallmentBreakdown: {
          inst: (typeof selectedInstallments)[number];
          allocatedCents: number;
          principalAllocatedCents: number;
          chargesAllocatedCents: number;
        }[] = [];

        for (const inst of selectedInstallments) {
          const unpaidCents = inst.amountCents - inst.paidCents;
          const chargesRemaining = Math.max(0, (inst.chargesCents || 0) - (inst.paidChargesCents || 0));
          const chargesAllocated = Math.min(unpaidCents, chargesRemaining);
          const principalAllocated = unpaidCents - chargesAllocated;

          totalBatchCents += unpaidCents;
          totalPrincipalAllocatedCents += principalAllocated;
          totalChargesAllocatedCents += chargesAllocated;

          perInstallmentBreakdown.push({
            inst,
            allocatedCents: unpaidCents,
            principalAllocatedCents: principalAllocated,
            chargesAllocatedCents: chargesAllocated,
          });
        }

        const effectiveReceiverId =
          destination === 'SELLER_HANDS' ? agreement.sellerId : currentUserId;

        const payment = await tx.creditPayment.create({
          data: {
            agreementId: agreement.id,
            companyId: agreementCompanyId,
            amountCents: totalBatchCents,
            principalPaidCents: totalPrincipalAllocatedCents,
            chargesPaidCents: totalChargesAllocatedCents,
            paymentMethod,
            receivedByRole: destination === 'SELLER_HANDS' ? 'SELLER' : currentUserRole,
            receiverUserId: effectiveReceiverId,
            destination,
            paidAt: paymentDate,
            receiptUrl,
            notes:
              notes ||
              `Baixa em lote de ${selectedInstallments.length} parcela(s): #${selectedInstallments.map((s) => s.installmentNumber).join(', #')}`,
            idempotencyKey: effectiveIdempotencyKey,
          },
        });

        const effectiveRate =
          agreement.installmentCommissionRate !== undefined &&
          agreement.installmentCommissionRate !== null
            ? agreement.installmentCommissionRate
            : (opCfg.creditInstallmentCommissionPercent ?? 10) / 100;

        const allocationsCreated: any[] = [];
        const commissionsCreated: any[] = [];
        const chargesToSyncInCash: {
          installmentId: string;
          installmentNumber: number;
          chargeId: string;
          amountCents: number;
          paymentDateIso: string;
        }[] = [];

        for (const item of perInstallmentBreakdown) {
          const { inst, allocatedCents, principalAllocatedCents, chargesAllocatedCents } = item;

          const alloc = await tx.creditPaymentAllocation.create({
            data: {
              paymentId: payment.id,
              installmentId: inst.id,
              allocatedCents,
              principalAllocatedCents,
              chargesAllocatedCents,
            },
          });
          allocationsCreated.push(alloc);

          await tx.creditInstallment.update({
            where: { id: inst.id },
            data: {
              paidCents: inst.amountCents,
              paidChargesCents: inst.chargesCents || 0,
              status: 'PAID',
              paidAt: paymentDate,
            },
          });

          const instCommissionCents = Math.round(principalAllocatedCents * effectiveRate);
          if (instCommissionCents > 0) {
            const comm = await tx.creditCommission.create({
              data: {
                agreementId: agreement.id,
                paymentId: payment.id,
                sellerId: agreement.sellerId,
                companyId: agreementCompanyId,
                amountCents: instCommissionCents,
                status: 'RELEASED',
                type: 'INSTALLMENT',
                createdAt: paymentDate,
              },
            });
            commissionsCreated.push(comm);
          }

          if (
            inst.asaasCharge &&
            inst.asaasCharge.status !== 'RECEIVED' &&
            inst.asaasCharge.status !== 'RECEIVED_IN_CASH' &&
            inst.asaasCharge.status !== 'REFUNDED' &&
            inst.asaasCharge.status !== 'DELETED'
          ) {
            chargesToSyncInCash.push({
              installmentId: inst.id,
              installmentNumber: inst.installmentNumber,
              chargeId: inst.asaasCharge.externalId,
              amountCents: allocatedCents,
              paymentDateIso: paymentDate.toISOString().split('T')[0],
            });
          }
        }

        const remainingOpenCount = await tx.creditInstallment.count({
          where: {
            agreementId: agreement.id,
            status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] },
          },
        });

        let newRemainingPrincipalCents = Math.max(
          0,
          agreement.remainingPrincipalCents - totalPrincipalAllocatedCents
        );
        const newPaidPrincipalCents = agreement.paidPrincipalCents + totalPrincipalAllocatedCents;
        let newRemainingChargesCents = Math.max(
          0,
          (agreement.remainingChargesCents || 0) - totalChargesAllocatedCents
        );
        const isSettled =
          remainingOpenCount === 0 ||
          (newRemainingPrincipalCents <= 0 && newRemainingChargesCents <= 0);
        if (isSettled) {
          newRemainingPrincipalCents = 0;
          newRemainingChargesCents = 0;
        }

        await tx.creditAgreement.update({
          where: { id: agreement.id },
          data: {
            remainingPrincipalCents: newRemainingPrincipalCents,
            paidPrincipalCents: newPaidPrincipalCents,
            remainingChargesCents: newRemainingChargesCents,
            status: isSettled ? 'SETTLED' : agreement.status,
          },
        });

        await recordOperationalAuditEvent(
          {
            companyId: agreementCompanyId,
            category: 'PAYMENT',
            action: 'CREDIT_BATCH_PAYMENT_RECEIVED',
            entityType: 'CREDIT_AGREEMENT',
            entityReference: `CRD-${String(agreement.id).slice(0, 8).toUpperCase()}`,
            entityId: agreement.id,
            previousValues: {
              remainingPrincipalCents: agreement.remainingPrincipalCents,
              remainingChargesCents: agreement.remainingChargesCents || 0,
            },
            newValues: {
              paymentId: payment.id,
              installmentIds,
              installmentNumbers: selectedInstallments.map((s) => s.installmentNumber),
              amountCents: totalBatchCents,
              principalPaidCents: totalPrincipalAllocatedCents,
              chargesPaidCents: totalChargesAllocatedCents,
              paymentMethod,
              commissionRate: effectiveRate,
              totalCommissionCents: commissionsCreated.reduce((acc, c) => acc + c.amountCents, 0),
              remainingPrincipalCents: newRemainingPrincipalCents,
              isSettled,
            },
            reason:
              notes ||
              `Baixa em lote de ${selectedInstallments.length} parcela(s) via ${paymentMethod}`,
            authorUserId: currentUserId,
            authorName: req.user?.name || 'Administrador',
            authorRole: currentUserRole,
            ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
          },
          tx
        );

        await tx.clientTimeline.create({
          data: {
            clientId: agreement.clientId,
            previousStatus: 'EM_ABERTO',
            newStatus: isSettled ? 'QUITADO' : 'PARCIALMENTE_PAGO',
            authorId: currentUserId,
            authorRole: currentUserRole,
            action: 'CREDIT_BATCH_PAYMENT_RECEIVED',
            reason: `Baixa em lote (${selectedInstallments.length} boletos) de R$ ${(totalBatchCents / 100).toFixed(2)} via ${paymentMethod}. Saldo restante: R$ ${(newRemainingPrincipalCents / 100).toFixed(2)}`,
          },
        });

        return {
          payment,
          totalBatchCents,
          principalPaidCents: totalPrincipalAllocatedCents,
          chargesPaidCents: totalChargesAllocatedCents,
          remainingPrincipalCents: newRemainingPrincipalCents,
          remainingChargesCents: newRemainingChargesCents,
          isSettled,
          allocations: allocationsCreated,
          commissions: commissionsCreated,
          settledInstallmentIds: selectedInstallments.map((s) => s.id),
          chargesToSyncInCash,
        };
      },
      {
        isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
        timeout: 20000,
        maxWait: 10000,
      }
    );

    const hasLocalTestOverride =
      process.env.NODE_ENV === 'test' &&
      Boolean(
        process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE &&
          /^http:\/\/(127\.0\.0\.1|localhost):\d+\/v3\/?$/.test(
            process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE.trim()
          )
      );
    const isSimMode =
      (process.env.EXTERNAL_SERVICES_DISABLED === 'true' || process.env.NODE_ENV === 'test') &&
      !hasLocalTestOverride;

    const asaasSyncItems: {
      installmentId: string;
      installmentNumber: number;
      chargeId: string;
      synced: boolean;
      status: string;
      message: string;
    }[] = [];

    let attemptedCount = 0;
    let syncedCount = 0;

    for (const c of txOut.chargesToSyncInCash) {
      const chargeCfg = await getCompanyAsaasConfigForExistingCharge(agreementCompanyId, c.chargeId);
      const canCallAsaas =
        chargeCfg.mode !== 'DISABLED' &&
        (Boolean(chargeCfg.apiKey && chargeCfg.apiKey.trim()) || isSimMode);

      if (!canCallAsaas) {
        asaasSyncItems.push({
          installmentId: c.installmentId,
          installmentNumber: c.installmentNumber,
          chargeId: c.chargeId,
          synced: false,
          status: 'ASAAS_DISABLED',
          message: 'Asaas inativo para sincronização automática.',
        });
        continue;
      }

      attemptedCount++;
      const valueReais = Number((c.amountCents / 100.0).toFixed(2));
      try {
        await notifyAsaasReceiveInCash(
          agreementCompanyId,
          c.chargeId,
          c.paymentDateIso,
          valueReais
        );
        await prisma.asaasCharge.update({
          where: { externalId: c.chargeId },
          data: {
            isManualPaymentSync: true,
            status: 'RECEIVED_IN_CASH',
            settledAt: new Date(),
          },
        });
        syncedCount++;
        asaasSyncItems.push({
          installmentId: c.installmentId,
          installmentNumber: c.installmentNumber,
          chargeId: c.chargeId,
          synced: true,
          status: 'RECEIVED_IN_CASH',
          message: 'Sincronizado no Asaas (RECEIVED_IN_CASH).',
        });
        await recordOperationalAuditEvent({
          companyId: agreementCompanyId,
          category: 'PAYMENT',
          action: 'ASAAS_RECEIVE_IN_CASH_SYNCED',
          entityType: 'CREDIT_PAYMENT',
          entityReference: `CRD-${String(agreementId).slice(0, 8).toUpperCase()}`,
          entityId: txOut.payment.id,
          previousValues: { chargeId: c.chargeId },
          newValues: {
            chargeId: c.chargeId,
            installmentId: c.installmentId,
            installmentNumber: c.installmentNumber,
            status: 'RECEIVED_IN_CASH',
            value: valueReais,
            paymentDate: c.paymentDateIso,
          },
          reason: `Baixa em lote sincronizada no Asaas via receiveInCash (Parcela #${c.installmentNumber})`,
          authorUserId: currentUserId,
          authorName: req.user?.name || 'Administrador',
          authorRole: currentUserRole,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        }).catch(() => {});
      } catch (err: any) {
        const errMsg = err?.message || String(err);
        asaasSyncItems.push({
          installmentId: c.installmentId,
          installmentNumber: c.installmentNumber,
          chargeId: c.chargeId,
          synced: false,
          status: 'SYNC_FAILED',
          message: errMsg,
        });
        await recordOperationalAuditEvent({
          companyId: agreementCompanyId,
          category: 'PAYMENT',
          action: 'ASAAS_RECEIVE_IN_CASH_FAILED',
          entityType: 'CREDIT_PAYMENT',
          entityReference: `CRD-${String(agreementId).slice(0, 8).toUpperCase()}`,
          entityId: txOut.payment.id,
          previousValues: { chargeId: c.chargeId },
          newValues: {
            chargeId: c.chargeId,
            installmentId: c.installmentId,
            installmentNumber: c.installmentNumber,
            error: errMsg,
          },
          reason: `Baixa em lote mantida localmente; falha no receiveInCash Asaas: ${errMsg}`,
          authorUserId: currentUserId,
          authorName: req.user?.name || 'Administrador',
          authorRole: currentUserRole,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        }).catch(() => {});
      }
    }

    const asaasSync = {
      attempted: attemptedCount > 0,
      synced: attemptedCount > 0 && syncedCount === attemptedCount,
      partialSuccess: syncedCount > 0 && syncedCount < attemptedCount,
      attemptedCount,
      syncedCount,
      failedCount: Math.max(0, attemptedCount - syncedCount),
      status:
        txOut.chargesToSyncInCash.length === 0
          ? 'NO_ASAAS_CHARGE'
          : attemptedCount === 0
            ? 'ASAAS_DISABLED'
            : syncedCount === attemptedCount
              ? 'RECEIVED_IN_CASH'
              : syncedCount > 0
                ? 'PARTIAL_SYNC'
                : 'SYNC_FAILED',
      message:
        txOut.chargesToSyncInCash.length === 0
          ? 'Baixa em lote registrada localmente (parcelas sem cobrança Asaas).'
          : attemptedCount === 0
            ? 'Baixa em lote registrada localmente (Asaas inativo para sincronização).'
            : syncedCount === attemptedCount
              ? `Baixa em lote concluída e ${syncedCount} cobrança(s) sincronizada(s) no Asaas (RECEIVED_IN_CASH).`
              : `Baixa em lote concluída localmente (${syncedCount}/${attemptedCount} cobranças sincronizadas no Asaas).`,
      items: asaasSyncItems,
    };

    let serasaAutoRemoval: any = null;
    if (txOut.isSettled) {
      try {
        serasaAutoRemoval = await triggerAutoSerasaRemovalOnDebtChange({
          companyId: agreementCompanyId,
          agreementId,
          triggerType: 'SETTLEMENT',
          actorUserId: currentUserId,
          actorName: req.user?.name || 'Admin/Sistema',
          reason: 'Quitação integral via baixa em lote — exclusão Serasa (Súmula 548 STJ).',
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        });
      } catch (serasaErr) {
        console.warn('[Credit Batch Payment] Aviso ao disparar baixa automática Serasa:', serasaErr);
      }
    }

    const totalCommCents = txOut.commissions.reduce((acc: number, c: any) => acc + (c.amountCents || 0), 0);

    res.status(201).json({
      success: true,
      payment: txOut.payment,
      paymentId: txOut.payment.id,
      amount: Number((txOut.totalBatchCents / 100).toFixed(2)),
      amountCents: txOut.totalBatchCents,
      principalPaidCents: txOut.principalPaidCents,
      chargesPaidCents: txOut.chargesPaidCents,
      remainingPrincipalCents: txOut.remainingPrincipalCents,
      remainingPrincipal: Number((txOut.remainingPrincipalCents / 100).toFixed(2)),
      remainingChargesCents: txOut.remainingChargesCents,
      remainingCharges: Number((txOut.remainingChargesCents / 100).toFixed(2)),
      isSettled: txOut.isSettled,
      paidCount: txOut.settledInstallmentIds.length,
      settledInstallmentIds: txOut.settledInstallmentIds,
      allocations: txOut.allocations,
      allocationsCount: txOut.allocations.length,
      commissions: txOut.commissions,
      commissionGenerated: Number((totalCommCents / 100).toFixed(2)),
      commissionGeneratedCents: totalCommCents,
      asaasSync,
      ...(serasaAutoRemoval ? { serasaAutoRemoval } : {}),
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({
        error: error.message,
        ...(error.code ? { code: error.code } : {}),
      });
      return;
    }
    console.error('Error registering batch credit payment:', error);
    res.status(500).json({ error: error.message || 'Erro ao processar baixa em lote de boletos' });
  }
});

/**
 * PUT /api/credit/agreements/:agreementId/installments/:installmentId
 * Edição de vencimento, valor e observação de parcela não paga, recalculando saldo do contrato
 * e sincronizando cobrança aberta no Asaas via PUT /v3/payments/{asaasPaymentId}.
 */
router.put('/agreements/:agreementId/installments/:installmentId', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  const agreementId = req.params.agreementId as string;
  const installmentId = req.params.installmentId as string;
  const requesterCompanyId = req.user?.companyId;
  const currentUserId = req.user?.id;
  const currentUserRole = String(req.user?.role || '').toUpperCase();

  if (!currentUserId) {
    res.status(401).json({ error: 'Usuário não identificado.' });
    return;
  }

  if (!isStrictCreditAdmin(req)) {
    res.status(403).json({
      error: 'Acesso negado: edição de parcelas e boletos é restrita a ADMIN, COMPANY_ADMIN e SUPER_ADMIN.',
    });
    return;
  }

  if (!requesterCompanyId && currentUserRole !== 'SUPER_ADMIN') {
    res.status(403).json({ error: 'Empresa não identificada.' });
    return;
  }

  try {
    const existingAgreement = await prisma.creditAgreement.findUnique({
      where: { id: agreementId },
      select: { id: true, companyId: true },
    });
    if (!existingAgreement) {
      res.status(404).json({ error: 'Contrato de crediário não encontrado.' });
      return;
    }
    if (currentUserRole !== 'SUPER_ADMIN' && existingAgreement.companyId !== requesterCompanyId) {
      res.status(403).json({
        error: 'Isolamento multi-tenant: proibido editar parcelas de contrato de outra empresa.',
      });
      return;
    }

    const rawInstallment = await prisma.creditInstallment.findUnique({
      where: { id: installmentId },
      include: {
        asaasCharge: true,
        agreement: { select: { companyId: true } },
      },
    });
    if (!rawInstallment) {
      res.status(404).json({ error: 'Parcela não encontrada.' });
      return;
    }
    if (currentUserRole !== 'SUPER_ADMIN' && rawInstallment.agreement.companyId !== requesterCompanyId) {
      res.status(403).json({
        error: 'Isolamento multi-tenant: parcela pertence a outra empresa.',
      });
      return;
    }
    if (rawInstallment.agreementId !== agreementId) {
      res.status(400).json({ error: 'A parcela informada não pertence a este contrato.' });
      return;
    }

    if (
      rawInstallment.status === 'PAID' ||
      rawInstallment.status === 'RENEGOTIATED' ||
      rawInstallment.paidCents >= rawInstallment.amountCents
    ) {
      res.status(400).json({
        error: 'Parcelas já quitadas ou renegociadas não podem ser editadas.',
        code: 'INSTALLMENT_ALREADY_PAID',
      });
      return;
    }

    const { dueDate: rawDueDate, amountCents: rawAmountCents, amount: rawAmount, notes, observation } = req.body || {};
    const hasDueDate = rawDueDate !== undefined && rawDueDate !== null && String(rawDueDate).trim() !== '';
    const hasAmount =
      (rawAmountCents !== undefined && rawAmountCents !== null && String(rawAmountCents).trim() !== '') ||
      (rawAmount !== undefined && rawAmount !== null && String(rawAmount).trim() !== '');
    const rawNoteStr = notes ?? observation;
    const hasNotes = typeof rawNoteStr === 'string';

    if (!hasDueDate && !hasAmount && !hasNotes) {
      res.status(400).json({
        error: 'Informe ao menos um campo para atualizar (dueDate, amountCents/amount ou notes).',
      });
      return;
    }

    let nextDueDate = rawInstallment.dueDate;
    let nextDueDateYmd = rawInstallment.dueDate.toISOString().split('T')[0];

    if (hasDueDate) {
      const dueStr = String(rawDueDate).trim();
      const ymdMatch = dueStr.match(/^(\d{4})-(\d{2})-(\d{2})/);
      if (ymdMatch) {
        const ymd = `${ymdMatch[1]}-${ymdMatch[2]}-${ymdMatch[3]}`;
        const parsedNoon = new Date(`${ymd}T12:00:00.000Z`);
        if (Number.isNaN(parsedNoon.getTime())) {
          res.status(400).json({ error: 'Data de vencimento inválida.' });
          return;
        }
        nextDueDate = parsedNoon;
        nextDueDateYmd = ymd;
      } else {
        const parsedFull = new Date(dueStr);
        if (Number.isNaN(parsedFull.getTime())) {
          res.status(400).json({ error: 'Data de vencimento inválida.' });
          return;
        }
        nextDueDate = parsedFull;
        nextDueDateYmd = parsedFull.toISOString().split('T')[0];
      }
    }

    let nextAmountCents = rawInstallment.amountCents;
    if (hasAmount) {
      const computed =
        rawAmountCents !== undefined && rawAmountCents !== null && String(rawAmountCents).trim() !== ''
          ? Math.round(Number(rawAmountCents))
          : Math.round(Number(String(rawAmount).replace(',', '.')) * 100);
      if (!Number.isFinite(computed) || computed <= 0) {
        res.status(400).json({ error: 'Valor da parcela inválido.' });
        return;
      }
      if (computed <= rawInstallment.paidCents) {
        res.status(400).json({
          error: `O novo valor (R$ ${(computed / 100).toFixed(2)}) não pode ser menor ou igual ao valor já pago nesta parcela (R$ ${(rawInstallment.paidCents / 100).toFixed(2)}).`,
        });
        return;
      }
      nextAmountCents = computed;
    }

    const openAsaasCharge =
      rawInstallment.asaasCharge &&
      (rawInstallment.asaasCharge.status === 'PENDING' ||
        rawInstallment.asaasCharge.status === 'OVERDUE')
        ? rawInstallment.asaasCharge
        : null;

    if (openAsaasCharge && nextAmountCents < 500) {
      res.status(400).json({
        error: 'O valor mínimo permitido para boleto/cobrança integrada no Asaas é R$ 5,00 (500 centavos).',
        code: 'ASAAS_MIN_AMOUNT_500_CENTS',
      });
      return;
    }

    const cleanNote = hasNotes && String(rawNoteStr).trim() ? String(rawNoteStr).trim() : null;
    const companyId = existingAgreement.companyId;
    const todayBrtStart = toBrtStartOfDay(new Date());

    const txResult = await prisma.$transaction(
      async (tx) => {
        await tx.$queryRaw`SELECT id FROM "CreditAgreement" WHERE id = ${agreementId} FOR UPDATE`;

        const agreement = await tx.creditAgreement.findUnique({
          where: { id: agreementId },
        });
        if (!agreement) {
          throw { status: 404, message: 'Contrato não encontrado.' };
        }

        const currentInst = await tx.creditInstallment.findUnique({
          where: { id: installmentId },
          include: { asaasCharge: true },
        });
        if (!currentInst || currentInst.status === 'PAID' || currentInst.status === 'RENEGOTIATED') {
          throw {
            status: 400,
            code: 'INSTALLMENT_ALREADY_PAID',
            message: 'Parcelas já quitadas ou renegociadas não podem ser editadas.',
          };
        }

        const nextChargesCents = Math.min(currentInst.chargesCents || 0, nextAmountCents);
        const nextPrincipalCents = Math.max(0, nextAmountCents - nextChargesCents);
        const nextStatus =
          currentInst.paidCents > 0
            ? 'PARTIALLY_PAID'
            : nextDueDate < todayBrtStart
              ? 'OVERDUE'
              : 'PENDING';

        const updatedInstallment = await tx.creditInstallment.update({
          where: { id: installmentId },
          data: {
            dueDate: nextDueDate,
            amountCents: nextAmountCents,
            principalCents: nextPrincipalCents,
            chargesCents: nextChargesCents,
            status: nextStatus,
          },
          include: { asaasCharge: true },
        });

        const allActiveInsts = await tx.creditInstallment.findMany({
          where: {
            agreementId: agreement.id,
            status: { not: 'RENEGOTIATED' },
          },
        });

        const totalActiveAmountCents = allActiveInsts.reduce((s, i) => s + i.amountCents, 0);
        const totalUnpaidCents = allActiveInsts.reduce(
          (s, i) => s + Math.max(0, i.amountCents - i.paidCents),
          0
        );
        const totalUnpaidChargesCents = allActiveInsts.reduce(
          (s, i) => s + Math.max(0, (i.chargesCents || 0) - (i.paidChargesCents || 0)),
          0
        );
        const newRemainingPrincipalCents = Math.max(0, totalUnpaidCents - totalUnpaidChargesCents);
        const newFinancedPrincipalCents = Math.max(
          0,
          totalActiveAmountCents - (agreement.renegotiationChargesCents || 0)
        );
        const newTotalSaleCents = agreement.downPaymentCents + newFinancedPrincipalCents;

        const updatedAgreement = await tx.creditAgreement.update({
          where: { id: agreement.id },
          data: {
            totalSaleCents: newTotalSaleCents,
            financedPrincipalCents: newFinancedPrincipalCents,
            remainingPrincipalCents: newRemainingPrincipalCents,
            remainingChargesCents: totalUnpaidChargesCents,
          },
        });

        await recordOperationalAuditEvent(
          {
            companyId,
            category: 'CONTRACT',
            action: 'CREDIT_INSTALLMENT_UPDATED',
            entityType: 'CREDIT_INSTALLMENT',
            entityReference: `CRD-${String(agreementId).slice(0, 8).toUpperCase()}#P${currentInst.installmentNumber}`,
            entityId: currentInst.id,
            previousValues: {
              dueDate: currentInst.dueDate.toISOString(),
              amountCents: currentInst.amountCents,
              status: currentInst.status,
              agreementRemainingPrincipalCents: agreement.remainingPrincipalCents,
            },
            newValues: {
              dueDate: updatedInstallment.dueDate.toISOString(),
              amountCents: updatedInstallment.amountCents,
              status: updatedInstallment.status,
              agreementRemainingPrincipalCents: updatedAgreement.remainingPrincipalCents,
              observation: cleanNote,
            },
            reason:
              cleanNote ||
              `Alteração da Parcela #${currentInst.installmentNumber} (vencimento/valor) pelo Admin`,
            authorUserId: currentUserId,
            authorName: req.user?.name || 'Administrador',
            authorRole: currentUserRole,
            ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
          },
          tx
        );

        return { updatedInstallment, updatedAgreement };
      },
      {
        isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
        timeout: 15000,
      }
    );

    let asaasSync: {
      attempted: boolean;
      synced: boolean;
      status: string;
      chargeId?: string;
      message: string;
    } = {
      attempted: false,
      synced: false,
      status: 'NO_OPEN_ASAAS_CHARGE',
      message: 'Parcela atualizada localmente (sem boleto/cobrança Asaas em aberto).',
    };

    if (openAsaasCharge) {
      const hasLocalTestOverride =
        process.env.NODE_ENV === 'test' &&
        Boolean(
          process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE &&
            /^http:\/\/(127\.0\.0\.1|localhost):\d+\/v3\/?$/.test(
              process.env.ASAAS_SANDBOX_BASE_URL_OVERRIDE.trim()
            )
        );
      const isSimMode =
        (process.env.EXTERNAL_SERVICES_DISABLED === 'true' || process.env.NODE_ENV === 'test') &&
        !hasLocalTestOverride;

      const chargeCfg = await getCompanyAsaasConfigForExistingCharge(
        companyId,
        openAsaasCharge.externalId
      );
      const canCallAsaas =
        chargeCfg.mode !== 'DISABLED' &&
        (Boolean(chargeCfg.apiKey && chargeCfg.apiKey.trim()) || isSimMode);

      if (!canCallAsaas) {
        asaasSync = {
          attempted: false,
          synced: false,
          status: 'ASAAS_DISABLED',
          chargeId: openAsaasCharge.externalId,
          message: 'Parcela atualizada localmente (integração Asaas inativa para envio).',
        };
      } else {
        const valueReais = Number((nextAmountCents / 100.0).toFixed(2));
        try {
          await updateAsaasPayment(companyId, openAsaasCharge.externalId, {
            dueDate: nextDueDateYmd,
            value: valueReais,
          });
          const nextChargeStatus =
            nextDueDate >= todayBrtStart ? 'PENDING' : openAsaasCharge.status;
          await prisma.asaasCharge.update({
            where: { id: openAsaasCharge.id },
            data: {
              dueDate: nextDueDate,
              nominalValueCents: nextAmountCents,
              status: nextChargeStatus,
              isManualPaymentSync: true,
            },
          });
          asaasSync = {
            attempted: true,
            synced: true,
            status: 'UPDATED',
            chargeId: openAsaasCharge.externalId,
            message: 'Parcela e boleto/cobrança Asaas atualizados com sucesso.',
          };
        } catch (asaasErr: any) {
          const errMsg = asaasErr?.message || String(asaasErr);
          asaasSync = {
            attempted: true,
            synced: false,
            status: 'SYNC_FAILED',
            chargeId: openAsaasCharge.externalId,
            message: `Parcela atualizada localmente, porém o Asaas recusou ou falhou ao atualizar o boleto (${errMsg}).`,
          };
        }
      }
    }

    const refreshedInstallment = await prisma.creditInstallment.findUnique({
      where: { id: installmentId },
      include: { asaasCharge: true },
    });

    res.json({
      success: true,
      installment: refreshedInstallment || txResult.updatedInstallment,
      agreement: {
        id: txResult.updatedAgreement.id,
        totalSaleCents: txResult.updatedAgreement.totalSaleCents,
        financedPrincipalCents: txResult.updatedAgreement.financedPrincipalCents,
        remainingPrincipalCents: txResult.updatedAgreement.remainingPrincipalCents,
        remainingPrincipal: Number(
          (txResult.updatedAgreement.remainingPrincipalCents / 100).toFixed(2)
        ),
        remainingChargesCents: txResult.updatedAgreement.remainingChargesCents,
      },
      asaasSync,
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({
        error: error.message,
        ...(error.code ? { code: error.code } : {}),
      });
      return;
    }
    console.error('Error updating credit installment:', error);
    res.status(500).json({ error: error.message || 'Erro ao atualizar parcela do crediário' });
  }
});

/**
 * POST /api/credit/payments/:id/reverse
 * Estornar um recebimento específico com ajuste rastreável de comissão se já tiver sido paga
 */
router.post('/payments/:id/reverse', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const paymentId = req.params.id as string;
    const companyId = req.user?.companyId;
    const authorId = req.user?.id;

    if (!companyId || !authorId) {
      res.status(401).json({ error: 'Usuário ou empresa não identificado' });
      return;
    }

    const { reason, idempotencyKey } = req.body;
    if (!reason || !String(reason).trim()) {
      res.status(400).json({ error: 'Motivo do estorno é obrigatório para fins de auditoria' });
      return;
    }

    const result = await prisma.$transaction(async (tx) => {
      // Primeiro localiza apenas os IDs para adquirir bloqueio pessimista ANTES de ler saldos/isReversed
      const paymentRef = await tx.creditPayment.findFirst({
        where: { id: paymentId, companyId },
        select: { id: true, agreementId: true },
      });

      if (!paymentRef) {
        throw { status: 404, message: 'Recebimento não encontrado' };
      }

      // Bloqueio pessimista no contrato E no pagamento ANTES da leitura do snapshot
      await tx.$queryRawUnsafe('SELECT id FROM "CreditAgreement" WHERE id = $1 FOR UPDATE', paymentRef.agreementId);
      await tx.$queryRawUnsafe('SELECT id FROM "CreditPayment" WHERE id = $1 FOR UPDATE', paymentRef.id);

      const payment = await tx.creditPayment.findFirst({
        where: { id: paymentId, companyId },
        include: {
          agreement: true,
          allocations: { include: { installment: true } },
          commissions: true,
        },
      });

      if (!payment) {
        throw { status: 404, message: 'Recebimento não encontrado' };
      }

      if (payment.isReversed) {
        return { success: true, alreadyReversed: true, remainingPrincipal: (payment.agreement.remainingPrincipalCents / 100) };
      }

      // Reverter cada alocação nas parcelas (principal e encargos separados)
      for (const alloc of payment.allocations) {
        const inst = alloc.installment;
        const newPaidCents = Math.max(0, inst.paidCents - alloc.allocatedCents);
        const allocCharges = alloc.chargesAllocatedCents || 0;
        const newPaidChargesCents = Math.max(0, (inst.paidChargesCents || 0) - allocCharges);
        const newStatus = newPaidCents === 0 ? 'PENDING' : 'PARTIALLY_PAID';

        await tx.creditInstallment.update({
          where: { id: inst.id },
          data: {
            paidCents: newPaidCents,
            paidChargesCents: newPaidChargesCents,
            status: newStatus,
            paidAt: null,
          },
        });
      }

      // Atualizar saldo do contrato
      const reversedChargesCents = Math.min(payment.amountCents, payment.chargesPaidCents || 0);
      const reversedPrincipalCents = payment.principalPaidCents ?? Math.max(0, payment.amountCents - reversedChargesCents);
      const newRemainingCents = payment.agreement.remainingPrincipalCents + reversedPrincipalCents;
      const newPaidPrincipalCents = Math.max(0, payment.agreement.paidPrincipalCents - reversedPrincipalCents);
      const newRemainingChargesCents = (payment.agreement.remainingChargesCents || 0) + reversedChargesCents;

      await tx.creditAgreement.update({
        where: { id: payment.agreementId },
        data: {
          remainingPrincipalCents: newRemainingCents,
          paidPrincipalCents: newPaidPrincipalCents,
          remainingChargesCents: newRemainingChargesCents,
          status: 'ACTIVE',
        },
      });

      // Tratar comissões geradas por este recebimento
      for (const commission of payment.commissions) {
        if (commission.monthlyClosingId || commission.status === 'PAID') {
          // Se já foi incluída em fechamento mensal ou já foi paga, NÃO apaga o histórico!
          // Gera registro de ajuste/débito rastreável para a próxima competência
          await tx.creditCommissionAdjustment.create({
            data: {
              companyId,
              sellerId: commission.sellerId,
              agreementId: payment.agreementId,
              paymentId: payment.id,
              commissionId: commission.id,
              monthlyClosingId: commission.monthlyClosingId || null,
              amountCents: -Math.abs(commission.amountCents),
              reason: `Estorno de recebimento pago/fechado #${payment.id}. Motivo: ${reason}`,
              status: 'PENDING',
              idempotencyKey: idempotencyKey ? `${idempotencyKey}_adj_${commission.id}` : undefined,
            },
          });
          await tx.creditCommission.update({
            where: { id: commission.id },
            data: {
              isReversed: true,
              reversedAt: new Date(),
              reversalReason: String(reason).trim(),
              status: commission.status === 'PAID' ? 'PAID' : 'REVERSED',
            },
          });
        } else {
          // Se ainda estava liberada em mês aberto (não paga), cancela a comissão diretamente
          await tx.creditCommission.update({
            where: { id: commission.id },
            data: {
              isReversed: true,
              reversedAt: new Date(),
              reversalReason: String(reason).trim(),
              status: commission.status === 'PAID' ? 'PAID' : 'REVERSED',
            },
          });
        }
      }

      // Marcar pagamento como estornado
      await tx.creditPayment.update({
        where: { id: payment.id },
        data: {
          isReversed: true,
          reversedAt: new Date(),
          reversedByUserId: authorId,
          reversalReason: String(reason).trim(),
        },
      });

      // Auditoria na timeline
      await tx.clientTimeline.create({
        data: {
          clientId: payment.agreement.clientId,
          previousStatus: 'RECEBIMENTO_CONFIRMADO',
          newStatus: 'RECEBIMENTO_ESTORNADO',
          authorId,
          authorRole: req.user?.role,
          action: 'CREDIT_PAYMENT_REVERSED',
          reason: `Estorno de recebimento no valor de R$ ${(payment.amountCents / 100).toFixed(2)}. Motivo: ${reason}`,
        },
      });

      await recordOperationalAuditEvent(
        {
          companyId,
          category: 'REVERSAL',
          action: 'CREDIT_PAYMENT_REVERSED',
          entityType: 'CREDIT_PAYMENT',
          entityReference: `CRD-${String(payment.agreementId).slice(0, 8).toUpperCase()}`,
          entityId: payment.id,
          previousValues: {
            isReversed: false,
            amountCents: payment.amountCents,
            remainingPrincipalCents: payment.agreement.remainingPrincipalCents,
          },
          newValues: {
            isReversed: true,
            remainingPrincipalCents: newRemainingCents,
          },
          reason: String(reason).trim(),
          authorUserId: authorId,
          authorName: req.user?.name || 'Administrador',
          authorRole: req.user?.role || null,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
          reviewAlert: {
            alertType: 'PAYMENT_REVERSAL_REVIEW',
            severity: 'ATTENTION',
            summary:
              'Estorno de recebimento de crediário registrado para conferência administrativa de saldos e comissões.',
            details: {
              paymentAmountCents: payment.amountCents,
              newRemainingCents,
            },
          },
        },
        tx
      );

      return { success: true, reversed: true, remainingPrincipal: (newRemainingCents / 100) };
    });

    res.json(result);
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({ error: error.message });
      return;
    }
    console.error('Error reversing credit payment:', error);
    res.status(500).json({ error: 'Erro ao estornar recebimento' });
  }
});

/**
 * POST /api/credit/agreements/:id/renegotiate
 * Renegociar saldo em aberto marcando parcelas anteriores como RENEGOTIATED sem duplicação de dívida
 */
function buildRenegotiationReplayResponse(reneg: any) {
  const remainingChargesCents = reneg.agreement?.remainingChargesCents ?? reneg.chargesCents ?? 0;
  return {
    success: true,
    idempotentReplay: true,
    renegotiationId: reneg.id,
    remainingPrincipalCents: reneg.newRemainingCents,
    remainingPrincipal: Number((reneg.newRemainingCents / 100).toFixed(2)),
    chargesCents: reneg.chargesCents || 0,
    remainingChargesCents,
    remainingCharges: Number((remainingChargesCents / 100).toFixed(2)),
    totalRenegotiatedCents:
      reneg.totalRenegotiatedCents ?? reneg.newRemainingCents + (reneg.chargesCents || 0),
    newInstallments: Array.isArray(reneg.newSchedule) ? reneg.newSchedule : [],
  };
}

router.post('/agreements/:id/renegotiate', authenticateToken, requireCreditAccess, requireCompanyFeature('renegociacao'), async (req: AuthRequest, res: Response) => {
  const id = req.params.id as string;
  const companyId = req.user?.companyId;
  const authorId = req.user?.id;
  const userRole = req.user?.role || 'ADMIN';
  const rawIdempotencyKey =
    req.body?.idempotencyKey ??
    req.headers['idempotency-key'] ??
    req.headers['x-idempotency-key'];
  const normalizedIdempotencyKey = typeof rawIdempotencyKey === 'string' ? rawIdempotencyKey.trim() : '';

  try {
    if (!companyId || !authorId) {
      res.status(401).json({ error: 'Usuário ou empresa não identificado' });
      return;
    }

    if (!isUserAdmin(req)) {
      res.status(403).json({
        error: 'Acesso negado: a carteira do vendedor é estritamente de consulta após a venda. Renegociações são restritas a gestores administrativos.',
      });
      return;
    }

    const authorUser = await prisma.user.findUnique({
      where: { id: authorId },
      select: { id: true, name: true, sellerBlocked: true },
    });
    if (!authorUser || authorUser.sellerBlocked) {
      res.status(403).json({
        error: 'Usuário bloqueado ou não autorizado para realizar renegociações.',
      });
      return;
    }

    if (!normalizedIdempotencyKey) {
      res.status(400).json({
        error: 'Chave de idempotência (idempotencyKey) é obrigatória para renegociação de contrato.',
        code: 'IDEMPOTENCY_KEY_REQUIRED',
      });
      return;
    }

    // 1. Pre-check de idempotência persistente antes de abrir transação serializável
    const existingRenegPre = await prisma.creditAgreementRenegotiation.findUnique({
      where: { idempotencyKey: normalizedIdempotencyKey },
      include: {
        agreement: {
          select: { id: true, companyId: true, remainingChargesCents: true },
        },
      },
    });
    if (existingRenegPre) {
      if (existingRenegPre.agreement?.companyId !== companyId || existingRenegPre.agreementId !== id) {
        res.status(409).json({
          error: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
          code: 'IDEMPOTENCY_KEY_CONFLICT',
        });
        return;
      }
      res.status(200).json(buildRenegotiationReplayResponse(existingRenegPre));
      return;
    }

    const installmentsCount =
      req.body.installmentsCount ?? req.body.newInstallmentsCount ?? req.body.numberOfInstallments;
    const periodicity = req.body.periodicity ?? req.body.frequency ?? 'MONTHLY';
    const firstDueDate = req.body.firstDueDate;
    const reason = req.body.reason ?? req.body.notes;

    if (!reason || !String(reason).trim()) {
      res.status(400).json({ error: 'Motivo da renegociação é obrigatório' });
      return;
    }

    const parsedCount = parseInt(String(installmentsCount ?? ''), 10);
    if (!Number.isFinite(parsedCount) || parsedCount < 1 || parsedCount > 120) {
      res.status(400).json({ error: 'Número de parcelas deve estar entre 1 e 120' });
      return;
    }

    const rawChargesCents = req.body.chargesCents ?? req.body.interestCents ?? req.body.lateFeeCents;
    const rawChargesBrl = req.body.charges ?? req.body.interest ?? req.body.lateFee;
    let parsedChargesCents = 0;
    if (rawChargesCents !== undefined && rawChargesCents !== null && rawChargesCents !== '') {
      const n = Number(rawChargesCents);
      if (!Number.isFinite(n) || !Number.isInteger(n) || n < 0) {
        res.status(400).json({ error: 'Encargos da renegociação (chargesCents) devem ser inteiro >= 0 em centavos' });
        return;
      }
      parsedChargesCents = n;
    } else if (rawChargesBrl !== undefined && rawChargesBrl !== null && rawChargesBrl !== '') {
      const n = Number(rawChargesBrl);
      if (!Number.isFinite(n) || n < 0) {
        res.status(400).json({ error: 'Encargos da renegociação devem ser maiores ou iguais a zero' });
        return;
      }
      parsedChargesCents = Math.round(n * 100);
    }

    const parsedFirstDueDate = new Date(firstDueDate || Date.now() + 30 * 24 * 3600 * 1000);
    if (Number.isNaN(parsedFirstDueDate.getTime())) {
      res.status(400).json({ error: 'Data de primeiro vencimento inválida' });
      return;
    }

    const trimmedReason = String(reason).trim();

    const result = await prisma.$transaction(async (tx) => {
      // Bloqueio pessimista no contrato
      await tx.$queryRaw`SELECT id FROM "CreditAgreement" WHERE id = ${id} FOR UPDATE`;

      const existingRenegInTx = await tx.creditAgreementRenegotiation.findUnique({
        where: { idempotencyKey: normalizedIdempotencyKey },
        include: {
          agreement: {
            select: { id: true, companyId: true, remainingChargesCents: true },
          },
        },
      });
      if (existingRenegInTx) {
        if (existingRenegInTx.agreement?.companyId !== companyId || existingRenegInTx.agreementId !== id) {
          throw {
            status: 409,
            code: 'IDEMPOTENCY_KEY_CONFLICT',
            message: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
          };
        }
        return {
          idempotentReplay: true as const,
          replayPayload: buildRenegotiationReplayResponse(existingRenegInTx),
          oldChargesToCancel: [] as string[],
        };
      }

      const agreement = await tx.creditAgreement.findFirst({
        where: { id, companyId },
        include: {
          installments: {
            orderBy: { installmentNumber: 'asc' },
            include: { asaasCharge: true },
          },
        },
      });

      if (!agreement) {
        throw { status: 404, message: 'Contrato de crediário não encontrado' };
      }

      const currentRemainingPrincipalCents = agreement.remainingPrincipalCents;
      const currentRemainingChargesCents = agreement.remainingChargesCents || 0;

      if (
        agreement.status === 'SETTLED' ||
        agreement.status === 'CANCELLED' ||
        (currentRemainingPrincipalCents <= 0 && currentRemainingChargesCents <= 0)
      ) {
        throw { status: 400, message: 'Contrato já quitado ou cancelado não permite renegociação' };
      }

      const paidInstallments = agreement.installments.filter((i) => i.status === 'PAID');
      // PROIBIDO dar delete físico, sobrescrever PAID ou deixar parcela em aberto cobrando em paralelo!
      // Liquidar apenas parcelas não quitadas e ainda não substituídas como RENEGOTIATED.
      const unsettledInstallments = agreement.installments.filter(
        (i) => i.status !== 'PAID' && i.status !== 'RENEGOTIATED'
      );

      for (const inst of unsettledInstallments) {
        await tx.creditInstallment.update({
          where: { id: inst.id },
          data: { status: 'RENEGOTIATED' },
        });
      }

      // Separar estritamente principal remanescente de encargos/mora em centavos exatos
      const totalNewChargesCents = currentRemainingChargesCents + parsedChargesCents;

      const principalSchedule =
        currentRemainingPrincipalCents > 0
          ? calculateCreditSchedule({
              totalSaleCents: currentRemainingPrincipalCents,
              downPaymentCents: 0,
              installmentsCount: parsedCount,
              periodicity,
              firstDueDate: parsedFirstDueDate,
            })
          : [];

      const chargesSchedule =
        totalNewChargesCents > 0
          ? calculateCreditSchedule({
              totalSaleCents: totalNewChargesCents,
              downPaymentCents: 0,
              installmentsCount: parsedCount,
              periodicity,
              firstDueDate: parsedFirstDueDate,
            })
          : [];

      const maxOldNumber = agreement.installments.reduce((max, i) => Math.max(max, i.installmentNumber), 0);
      const createdInstallments = [];

      for (let i = 0; i < parsedCount; i++) {
        const pItem = principalSchedule[i];
        const cItem = chargesSchedule[i];
        const instPrincipalCents = pItem?.amountCents ?? 0;
        const instChargesCents = cItem?.amountCents ?? 0;
        const instDueDate = pItem?.dueDate ?? cItem?.dueDate ?? parsedFirstDueDate;

        const inst = await tx.creditInstallment.create({
          data: {
            agreementId: agreement.id,
            installmentNumber: maxOldNumber + i + 1,
            dueDate: instDueDate,
            amountCents: instPrincipalCents + instChargesCents,
            principalCents: instPrincipalCents,
            chargesCents: instChargesCents,
            paidCents: 0,
            paidChargesCents: 0,
            status: 'PENDING',
          },
        });
        createdInstallments.push(inst);
      }

      // Atualizar contrato SEM alterar totalSaleCents, financedPrincipalCents ou remainingPrincipalCents (evita duplicação no caixa/receita)
      await tx.creditAgreement.update({
        where: { id: agreement.id },
        data: {
          installmentsCount: paidInstallments.length + parsedCount,
          periodicity,
          status: 'RENEGOTIATED',
          renegotiationChargesCents: (agreement.renegotiationChargesCents || 0) + parsedChargesCents,
          remainingChargesCents: totalNewChargesCents,
        },
      });

      await recordOperationalAuditEvent(
        {
          companyId,
          category: 'CONDITIONS',
          action: 'CREDIT_SCHEDULE_RENEGOTIATED',
          entityType: 'CREDIT_AGREEMENT',
          entityReference: `CRD-${String(agreement.id).slice(0, 8).toUpperCase()}`,
          entityId: agreement.id,
          previousValues: {
            remainingPrincipalCents: currentRemainingPrincipalCents,
            remainingChargesCents: currentRemainingChargesCents,
            openInstallmentsCount: unsettledInstallments.length,
            preservedPaidInstallmentsCount: paidInstallments.length,
            periodicity: agreement.periodicity,
          },
          newValues: {
            remainingPrincipalCents: currentRemainingPrincipalCents,
            chargesAddedCents: parsedChargesCents,
            remainingChargesCents: totalNewChargesCents,
            totalRenegotiatedCents: currentRemainingPrincipalCents + totalNewChargesCents,
            newInstallmentsCount: createdInstallments.length,
            periodicity,
          },
          reason: trimmedReason,
          authorUserId: authorId,
          authorName: req.user?.name || authorUser.name || 'Administrador',
          authorRole: userRole,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        },
        tx
      );

      // Registrar trilha imutável da renegociação
      const renegotiationRecord = await tx.creditAgreementRenegotiation.create({
        data: {
          agreementId: agreement.id,
          authorId,
          previousRemainingCents: currentRemainingPrincipalCents,
          newRemainingCents: currentRemainingPrincipalCents,
          chargesCents: parsedChargesCents,
          totalRenegotiatedCents: currentRemainingPrincipalCents + totalNewChargesCents,
          reason: trimmedReason,
          previousSchedule: unsettledInstallments.map((inst) => ({
            id: inst.id,
            installmentNumber: inst.installmentNumber,
            dueDate: inst.dueDate,
            amountCents: inst.amountCents,
            principalCents: inst.principalCents ?? Math.max(0, inst.amountCents - (inst.chargesCents || 0)),
            chargesCents: inst.chargesCents || 0,
            paidCents: inst.paidCents,
            status: inst.status,
          })) as any,
          newSchedule: createdInstallments as any,
          idempotencyKey: normalizedIdempotencyKey,
        },
      });

      await tx.clientTimeline.create({
        data: {
          clientId: agreement.clientId,
          previousStatus: 'EM_ABERTO',
          newStatus: 'RENEGOCIADO',
          authorId,
          authorRole: userRole,
          action: 'CREDIT_AGREEMENT_RENEGOTIATED',
          reason: `Renegociação em ${parsedCount}x (${periodicity}). Principal preservado: R$ ${(currentRemainingPrincipalCents / 100).toFixed(2)}${parsedChargesCents > 0 ? ` + encargos R$ ${(parsedChargesCents / 100).toFixed(2)}` : ''}. Motivo: ${trimmedReason}`,
        },
      });

      return {
        idempotentReplay: false as const,
        renegotiationId: renegotiationRecord.id,
        saleId: agreement.saleId,
        remainingPrincipalCents: currentRemainingPrincipalCents,
        chargesCents: parsedChargesCents,
        remainingChargesCents: totalNewChargesCents,
        newInstallments: createdInstallments,
        supersededInstallmentsCount: unsettledInstallments.length,
        preservedPaidInstallmentsCount: paidInstallments.length,
        oldChargesToCancel: unsettledInstallments
          .filter((i) => i.asaasCharge && i.asaasCharge.status !== 'RECEIVED' && i.asaasCharge.status !== 'RECEIVED_IN_CASH')
          .map((i) => i.asaasCharge!.externalId),
      };
    }, {
      isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
      timeout: 20000,
      maxWait: 10000,
    });

    if (result.idempotentReplay) {
      res.status(200).json(result.replayPayload);
      return;
    }

    // Cancelar boletos antigos no Asaas de forma assíncrona não-bloqueante
    for (const extId of result.oldChargesToCancel) {
      cancelAsaasPayment(companyId, extId).catch((err) =>
        console.warn(`[Asaas] Aviso ao cancelar cobrança antiga ${extId}:`, err)
      );
    }

    let confirmationReissued = false;
    if (result.saleId) {
      try {
        await invalidateAndReissueConfirmationOnSaleChange({
          companyId,
          saleId: result.saleId,
          reason: `Renegociação administrativa de crediário: ${trimmedReason}`,
          authorUserId: authorId,
          authorName: req.user?.name || authorUser.name || 'Administrador',
          authorRole: userRole,
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        });
        confirmationReissued = true;
      } catch (qrErr) {
        console.warn('[Credit Renegotiate] Aviso ao invalidar/reemitir QR pós-renegociação:', qrErr);
      }
    }

    let serasaAutoRemoval: any = null;
    try {
      serasaAutoRemoval = await triggerAutoSerasaRemovalOnDebtChange({
        companyId,
        agreementId: id,
        triggerType: 'RENEGOTIATION',
        actorUserId: authorId,
        actorName: req.user?.name || authorUser.name || 'Administrador',
        reason: `Renegociação de contrato (${trimmedReason}) — exclusão Serasa (Súmula 548 STJ).`,
        ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
      });
    } catch (serasaErr) {
      console.warn('[Credit Renegotiate] Aviso ao disparar baixa automática Serasa:', serasaErr);
    }

    res.json({
      success: true,
      idempotentReplay: false,
      renegotiationId: result.renegotiationId,
      remainingPrincipalCents: result.remainingPrincipalCents,
      remainingPrincipal: Number((result.remainingPrincipalCents / 100).toFixed(2)),
      chargesCents: result.chargesCents,
      remainingChargesCents: result.remainingChargesCents,
      remainingCharges: Number((result.remainingChargesCents / 100).toFixed(2)),
      totalRenegotiatedCents: result.remainingPrincipalCents + result.remainingChargesCents,
      newInstallments: result.newInstallments,
      supersededInstallmentsCount: result.supersededInstallmentsCount,
      preservedPaidInstallmentsCount: result.preservedPaidInstallmentsCount,
      confirmationReissued,
      ...(serasaAutoRemoval ? { serasaAutoRemoval } : {}),
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({
        error: error.message,
        ...(error.code ? { code: error.code } : {}),
      });
      return;
    }

    const isP2002Idempotency =
      error?.code === 'P2002' &&
      (String(error?.message).includes('idempotencyKey') || error?.meta?.target?.includes('idempotencyKey'));

    if (isP2002Idempotency || isConcurrencyConflictError(error)) {
      if (normalizedIdempotencyKey) {
        const existingConcurrent = await prisma.creditAgreementRenegotiation.findUnique({
          where: { idempotencyKey: normalizedIdempotencyKey },
          include: {
            agreement: {
              select: { id: true, companyId: true, remainingChargesCents: true },
            },
          },
        });
        if (existingConcurrent) {
          if (existingConcurrent.agreement?.companyId !== companyId || existingConcurrent.agreementId !== id) {
            res.status(409).json({
              error: 'Chave de idempotência já utilizada em outro contrato ou empresa.',
              code: 'IDEMPOTENCY_KEY_CONFLICT',
            });
            return;
          }
          res.status(200).json(buildRenegotiationReplayResponse(existingConcurrent));
          return;
        }
      }
      res.status(409).json({
        error: 'Conflito de concorrência detectado ao renegociar contrato. Tente novamente.',
        code: 'CONCURRENCY_CONFLICT',
      });
      return;
    }

    console.error('Error renegotiating credit agreement:', error);
    res.status(500).json({ error: error.message || 'Erro ao renegociar contrato' });
  }
});

/**
 * GET /api/credit/seller/portfolio & /api/credit/seller/my-portfolio
 * Carteira de crediário do vendedor (suporta sellerId para Admin)
 */
async function handleSellerPortfolio(req: AuthRequest, res: Response) {
  try {
    const companyId = req.user?.companyId;
    const currentUserId = req.user?.id;
    const isAdmin = isUserAdmin(req);

    if (!companyId || !currentUserId) {
      res.status(401).json({ error: 'Usuário não autenticado' });
      return;
    }

    // Se não for admin e tentar passar sellerId de outro vendedor, rejeita com 403
    if (!isAdmin && req.query.sellerId && req.query.sellerId !== currentUserId) {
      res.status(403).json({ error: 'Acesso negado: você só pode consultar sua própria carteira' });
      return;
    }

    // Se admin, permite consultar qualquer vendedor via query; senão, estritamente o próprio
    const targetSellerId = (isAdmin && req.query.sellerId) ? String(req.query.sellerId) : currentUserId;

    const seller = await prisma.user.findFirst({
      where: {
        id: targetSellerId,
        companyId,
        ...(isAdmin && req.query.sellerId ? { role: { in: ['SELLER', 'SELLER_MANAGER'] } } : {}),
      },
      select: { id: true, name: true, active: true, role: true },
    });

    if (!seller) {
      res.status(404).json({ error: 'Vendedor não encontrado' });
      return;
    }

    const targetCompetence = (req.query.competence as string | undefined)?.trim() || getCompetenceForDate(new Date());
    getCompetenceRange(targetCompetence);

    const rawAgreements = await prisma.creditAgreement.findMany({
      where: { companyId, sellerId: targetSellerId },
      include: {
        client: {
          select: { id: true, name: true, visibleCode: true, sequenceNumber: true, city: true, phone1: true },
        },
        installments: {
          orderBy: { installmentNumber: 'asc' },
          include: {
            asaasCharge: true,
            allocations: {
              include: {
                payment: {
                  include: {
                    commissions: {
                      select: {
                        id: true,
                        amountCents: true,
                        status: true,
                        monthlyClosingId: true,
                        createdAt: true,
                      },
                    },
                  },
                },
              },
            },
          },
        },
        payments: {
          where: { isReversed: false },
          orderBy: { paidAt: 'desc' },
        },
      },
      orderBy: { createdAt: 'desc' },
      take: Math.min(Math.max(Number(req.query.limit) || 500, 1), 1500),
      ...(Number(req.query.skip) > 0 ? { skip: Math.floor(Number(req.query.skip)) } : {}),
    });

    const now = new Date();
    let totalReceivableCents = 0;
    let overdueCents = 0;
    let totalSalesValueCents = 0;
    let totalDownPaymentValueCents = 0;
    let totalFinancedAmountCents = 0;
    let totalPaidPrincipalCents = 0;
    let totalRemainingPrincipalCents = 0;
    let futureEstimatedCommissionCents = 0;

    const agreements = rawAgreements.map((a) => {
      const financedAmountCents = (a as any).financedAmountCents || (a.totalSaleCents - a.downPaymentCents);
      const agreementFutureCommCents = Math.round(a.remainingPrincipalCents * a.installmentCommissionRate);
      const agreementReleasedCommCents = Math.round(a.paidPrincipalCents * a.installmentCommissionRate);
      const downPaymentCommCents = Math.round(a.downPaymentCents * a.initialCommissionRate);

      totalSalesValueCents += a.totalSaleCents;
      totalDownPaymentValueCents += a.downPaymentCents;
      totalFinancedAmountCents += financedAmountCents;
      totalPaidPrincipalCents += a.paidPrincipalCents;
      totalRemainingPrincipalCents += a.remainingPrincipalCents;
      futureEstimatedCommissionCents += agreementFutureCommCents;

      if (a.status === 'ACTIVE' || a.status === 'RENEGOTIATED') {
        totalReceivableCents += a.remainingPrincipalCents;
      }

      const installments = a.installments.map((inst) => {
        const isOverdue =
          (inst.status === 'PENDING' || inst.status === 'PARTIALLY_PAID' || inst.status === 'OVERDUE') &&
          new Date(inst.dueDate) < now;
        const unpaidCents = inst.amountCents - inst.paidCents;
        if (isOverdue && (a.status === 'ACTIVE' || a.status === 'RENEGOTIATED')) {
          overdueCents += unpaidCents;
        }

        const effectivePaidAt =
          inst.paidAt ||
          (inst.allocations && inst.allocations.length > 0
            ? inst.allocations[inst.allocations.length - 1].payment.paidAt
            : null);

        const installmentCommissionCents = Math.round(inst.paidCents * a.installmentCommissionRate);
        const installmentFutureCommCents = Math.round(unpaidCents * a.installmentCommissionRate);
        const instExpectedCommCents = Math.round(inst.amountCents * a.installmentCommissionRate);
        const instCompetence = effectivePaidAt ? getCompetenceForDate(new Date(effectivePaidAt)) : null;

        const linkedClosingId =
          inst.allocations
            ?.flatMap((al: any) => al.payment?.commissions || [])
            .find((c: any) => c.monthlyClosingId)?.monthlyClosingId || null;

        return {
          id: inst.id,
          installmentNumber: inst.installmentNumber,
          dueDate: inst.dueDate,
          amountCents: inst.amountCents,
          amountBrl: Number((inst.amountCents / 100).toFixed(2)),
          paidCents: inst.paidCents,
          paidPrincipalCents: inst.paidCents,
          paidPrincipalBrl: Number((inst.paidCents / 100).toFixed(2)),
          unpaidPrincipalCents: unpaidCents,
          unpaidPrincipalBrl: Number((unpaidCents / 100).toFixed(2)),
          status: inst.status,
          paidAt: effectivePaidAt,
          expectedCommissionCents: instExpectedCommCents,
          expectedCommissionBrl: Number((instExpectedCommCents / 100).toFixed(2)),
          accumulatedCommissionCents: installmentCommissionCents,
          accumulatedCommissionBrl: Number((installmentCommissionCents / 100).toFixed(2)),
          commissionCents: installmentCommissionCents,
          commissionBrl: Number((installmentCommissionCents / 100).toFixed(2)),
          futureEstimatedCommissionCents: installmentFutureCommCents,
          futureEstimatedCommissionBrl: Number((installmentFutureCommCents / 100).toFixed(2)),
          commissionExplanation: 'Previsão de 10% liberada proporcionalmente conforme o cliente paga o principal.',
          competence: instCompetence,
          monthlyClosingId: linkedClosingId,
          asaasCharge: inst.asaasCharge,
        };
      });

      const totalInstallmentsCount = a.installments.length;
      const paidInstallmentsCount = a.installments.filter((i) => i.status === 'PAID' || (i.amountCents - i.paidCents <= 0)).length;
      const partialInstallmentsCount = a.installments.filter((i) => i.paidCents > 0 && (i.amountCents - i.paidCents > 0)).length;
      const pendingInstallmentsCount = a.installments.filter((i) => i.paidCents === 0).length;

      const instAmounts = a.installments.map((i) => i.amountCents);
      const isUniform = instAmounts.length > 0 && instAmounts.every((amt) => amt === instAmounts[0]);
      const uniformInstallmentAmountCents = isUniform && instAmounts.length > 0 ? instAmounts[0] : null;
      const uniformInstallmentAmountBrl = uniformInstallmentAmountCents !== null ? Number((uniformInstallmentAmountCents / 100).toFixed(2)) : null;
      const distinctInstallmentAmountsBrl = Array.from(new Set(instAmounts)).map((amt) => Number((amt / 100).toFixed(2)));

      const instPctLabel = `${Math.round((a.installmentCommissionRate ?? 0.10) * 100)}%`;

      return {
        ...a,
        totalSaleBrl: Number((a.totalSaleCents / 100).toFixed(2)),
        downPaymentBrl: Number((a.downPaymentCents / 100).toFixed(2)),
        financedAmountCents,
        financedAmountBrl: Number((financedAmountCents / 100).toFixed(2)),
        paidPrincipalBrl: Number((a.paidPrincipalCents / 100).toFixed(2)),
        remainingPrincipalBrl: Number((a.remainingPrincipalCents / 100).toFixed(2)),
        totalInstallmentsCount,
        paidInstallmentsCount,
        partialInstallmentsCount,
        pendingInstallmentsCount,
        isUniform,
        uniformInstallmentAmountCents,
        uniformInstallmentAmountBrl,
        distinctInstallmentAmountsBrl,
        downPaymentCommissionRate: a.initialCommissionRate,
        downPaymentCommissionRateFormatted: `${Math.round(a.initialCommissionRate * 100)}%`,
        downPaymentCommissionRateDescription: `${Math.round(a.initialCommissionRate * 100)}% aplicado na entrada`,
        downPaymentCommissionCents: downPaymentCommCents,
        downPaymentCommissionBrl: Number((downPaymentCommCents / 100).toFixed(2)),
        downPaymentCommissionExplanation: `Comissão sobre a entrada, apurada e separada dos ${instPctLabel} das parcelas.`,
        installmentCommissionRate: a.installmentCommissionRate,
        installmentCommissionRateFormatted: instPctLabel,
        installmentCommissionExplanation: `Comissão de ${instPctLabel} sobre o principal recebido das parcelas.`,
        futureEstimatedCommissionCents: agreementFutureCommCents,
        futureEstimatedCommissionBrl: Number((agreementFutureCommCents / 100).toFixed(2)),
        futureEstimatedCommissionLabel: 'Previsão futura (condicional ao pagamento do principal pelo cliente)',
        releasedInstallmentCommissionCents: agreementReleasedCommCents,
        releasedInstallmentCommissionBrl: Number((agreementReleasedCommCents / 100).toFixed(2)),
        installments,
      };
    });

    // Comissões do vendedor
    const commissions = await prisma.creditCommission.findMany({
      where: { companyId, sellerId: targetSellerId },
      orderBy: { createdAt: 'desc' },
      include: {
        agreement: { select: { buyerName: true, client: { select: { name: true } } } },
      },
    });

    const adjustments = await prisma.creditCommissionAdjustment.findMany({
      where: { companyId, sellerId: targetSellerId },
      orderBy: { createdAt: 'desc' },
      take: Math.min(Math.max(Number(req.query.limit) || 500, 1), 1500),
      ...(Number(req.query.skip) > 0 ? { skip: Math.floor(Number(req.query.skip)) } : {}),
    });

    const releasedCents = commissions.filter((c) => c.status === 'RELEASED' && !c.isReversed).reduce((sum, c) => sum + c.amountCents, 0);
    const paidCents = commissions.filter((c) => c.status === 'PAID').reduce((sum, c) => sum + c.amountCents, 0);
    const pendingAdjustmentsCents = adjustments.filter((a) => a.status === 'PENDING').reduce((sum, a) => sum + a.amountCents, 0);
    const netCommissionPayableCents = Math.max(0, releasedCents - pendingAdjustmentsCents);

    // Comissão de 10% gerada por parcelas efetivamente recebidas no período do fechamento configurado (ou competência selecionada)
    const closingSchedule = await getCompanyClosingSchedule(companyId, targetCompetence);
    const hasExplicitCompQuery = Boolean(req.query.competence && String(req.query.competence).trim().length > 0);
    const defaultRange = getCompetenceRange(targetCompetence);

    const periodStart = hasExplicitCompQuery ? defaultRange.startDate : closingSchedule.startDate;
    const periodEndExclusive = hasExplicitCompQuery ? defaultRange.endDate : closingSchedule.queryEndDateExclusive;
    const periodDisplayEnd = hasExplicitCompQuery
      ? new Date(defaultRange.endDate.getTime() - 24 * 60 * 60 * 1000)
      : closingSchedule.displayEndDate;

    const monthPayments = await prisma.creditPayment.findMany({
      where: {
        companyId,
        agreement: { sellerId: targetSellerId },
        isReversed: false,
        paidAt: { gte: periodStart, lt: periodEndExclusive },
      },
      select: {
        id: true,
        agreementId: true,
        amountCents: true,
        paidAt: true,
        agreement: { select: { installmentCommissionRate: true } },
      },
    });
    const monthPaidInstallmentCommissionCents = monthPayments.reduce(
      (acc, p) => acc + Math.round(p.amountCents * (p.agreement?.installmentCommissionRate || 0.10)),
      0
    );
    const periodPaidPrincipalCents = monthPayments.reduce((acc, p) => acc + p.amountCents, 0);

    // Enriquece cada contrato com a comissão contabilizada dentro do período de fechamento atual
    const enrichedAgreements = agreements.map((ag) => {
      const agMonthPayments = monthPayments.filter((p) => p.agreementId === ag.id);
      const agPeriodCommCents = agMonthPayments.reduce(
        (acc, p) => acc + Math.round(p.amountCents * (ag.installmentCommissionRate || 0.10)),
        0
      );
      return {
        ...ag,
        periodPaidCommissionCents: agPeriodCommCents,
        periodPaidCommissionBrl: Number((agPeriodCommCents / 100).toFixed(2)),
        periodPaymentsCount: agMonthPayments.length,
      };
    });

    res.json({
      seller,
      selectedCompetence: targetCompetence,
      closingConfig: {
        startDate: periodStart,
        endDate: periodDisplayEnd,
        payoutDate: closingSchedule.payoutDate,
        isConfigured: closingSchedule.isConfigured,
      },
      periodPaidPrincipalCents,
      periodPaidPrincipal: Number((periodPaidPrincipalCents / 100).toFixed(2)),
      periodPaymentsCount: monthPayments.length,
      totalReceivableCents,
      totalReceivable: Number((totalReceivableCents / 100).toFixed(2)),
      overdueCents,
      overdueAmount: Number((overdueCents / 100).toFixed(2)),
      totalSalesValueCents,
      totalSalesValue: Number((totalSalesValueCents / 100).toFixed(2)),
      totalDownPaymentValueCents,
      totalDownPaymentValue: Number((totalDownPaymentValueCents / 100).toFixed(2)),
      totalFinancedAmountCents,
      totalFinancedAmount: Number((totalFinancedAmountCents / 100).toFixed(2)),
      totalRemainingPrincipalCents,
      totalRemainingPrincipal: Number((totalRemainingPrincipalCents / 100).toFixed(2)),
      totalPaidPrincipalCents,
      totalPaidPrincipal: Number((totalPaidPrincipalCents / 100).toFixed(2)),
      futureEstimatedCommissionCents,
      futureEstimatedCommission: Number((futureEstimatedCommissionCents / 100).toFixed(2)),
      futureEstimatedCommissionLabel: 'Previsão futura (condicional ao pagamento do principal pelo cliente)',
      monthPaidInstallmentCommissionCents,
      monthPaidInstallmentCommission: Number((monthPaidInstallmentCommissionCents / 100).toFixed(2)),
      releasedCommissionsCents: releasedCents,
      releasedCommissions: Number((releasedCents / 100).toFixed(2)),
      paidCommissionsCents: paidCents,
      paidCommissions: Number((paidCents / 100).toFixed(2)),
      pendingAdjustmentsCents,
      pendingAdjustments: Number((pendingAdjustmentsCents / 100).toFixed(2)),
      netCommissionPayableCents,
      netCommissionPayable: Number((netCommissionPayableCents / 100).toFixed(2)),
      agreements: enrichedAgreements,
      commissions,
      adjustments,
    });
  } catch (error: any) {
    console.error('Error fetching seller portfolio:', error);
    res.status(500).json({ error: error.message || 'Erro ao carregar carteira do vendedor' });
  }
}

router.get('/seller/portfolio', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), handleSellerPortfolio);
router.get('/seller/my-portfolio', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), handleSellerPortfolio);

/**
 * POST /api/credit/commissions/pay
 * Liquidação de lote de comissões liberadas do vendedor com compensação de ajustes
 */
async function handlePayCreditCommissions(req: AuthRequest, res: Response): Promise<void> {
  try {
    const companyId = req.user?.companyId;
    const authorId = req.user?.id;

    if (!companyId || !authorId) {
      res.status(401).json({ error: 'Usuário ou empresa não identificado' });
      return;
    }

    const {
      sellerId,
      commissionIds,
      paymentMethod = 'PIX',
      receiptUrl,
      notes,
      idempotencyKey,
    } = req.body;

    if (!sellerId) {
      res.status(400).json({ error: 'sellerId é obrigatório' });
      return;
    }

    const ids: string[] = Array.isArray(commissionIds) ? commissionIds : (req.body.commissionId ? [req.body.commissionId] : []);
    if (ids.length === 0) {
      res.status(400).json({ error: 'Selecione pelo menos uma comissão liberada para liquidar' });
      return;
    }

    const cleanIdempotencyKey = typeof idempotencyKey === 'string' && idempotencyKey.trim().length > 0
      ? idempotencyKey.trim()
      : null;

    if (cleanIdempotencyKey) {
      const alreadyPaid = await prisma.creditCommission.findMany({
        where: { companyId, payoutId: cleanIdempotencyKey, status: 'PAID' },
      });
      if (alreadyPaid.length > 0) {
        const grossCents = alreadyPaid.reduce((s, c) => s + c.amountCents, 0);
        res.json({
          success: true,
          deduplicated: true,
          payoutId: cleanIdempotencyKey,
          grossAmount: Number((grossCents / 100).toFixed(2)),
          commissionsPaidCount: alreadyPaid.length,
        });
        return;
      }
    }

    const payoutId = cleanIdempotencyKey || `payout_${Date.now()}_${Math.random().toString(36).substring(7)}`;

    const result = await prisma.$transaction(async (tx) => {
      // Bloqueio pessimista real (FOR UPDATE) nas comissões selecionadas e no vendedor
      await tx.$queryRaw`SELECT id FROM "User" WHERE id = ${sellerId} FOR UPDATE`;
      for (const cid of ids) {
        await tx.$queryRaw`SELECT id FROM "CreditCommission" WHERE id = ${cid} AND "companyId" = ${companyId} FOR UPDATE`;
      }

      const commissions = await tx.creditCommission.findMany({
        where: {
          id: { in: ids },
          companyId,
          sellerId,
        },
      });

      if (commissions.length !== ids.length) {
        throw { status: 400, message: 'Alguma das comissões selecionadas não pertence a este vendedor/empresa' };
      }

      // Comissões dos 10% das parcelas pertencem exclusivamente ao Fechamento Mensal de Crediário
      const installmentCommissions = commissions.filter((c) => c.type === 'INSTALLMENT');
      if (installmentCommissions.length > 0) {
        throw {
          status: 400,
          code: 'INSTALLMENT_COMMISSION_MONTHLY_ONLY',
          message: 'Comissões de parcelas posteriores (10%) devem ser liquidadas exclusivamente pelo Fechamento Mensal de Crediário, não pelo pagamento avulso.',
        };
      }

      const invalid = commissions.filter((c) => c.status !== 'RELEASED' || c.isReversed);
      if (invalid.length > 0) {
        throw { status: 400, message: 'Apenas comissões com status RELEASED podem ser liquidadas' };
      }

      const totalCommissionCents = commissions.reduce((sum, c) => sum + c.amountCents, 0);

      // Buscar ajustes de débito pendentes deste vendedor para compensar no repasse
      const pendingAdjustments = await tx.creditCommissionAdjustment.findMany({
        where: { companyId, sellerId, status: 'PENDING' },
      });

      let remainingCommissionToOffset = totalCommissionCents;
      let totalAdjustedCents = 0;

      for (const adj of pendingAdjustments) {
        if (remainingCommissionToOffset <= 0) break;
        // Normaliza com Math.abs: ajustes de estorno são gravados negativos (-Math.abs)
        const debitCents = Math.abs(adj.amountCents);
        if (debitCents <= 0) continue;
        if (remainingCommissionToOffset >= debitCents) {
          await tx.creditCommissionAdjustment.update({
            where: { id: adj.id },
            data: {
              status: 'APPLIED',
              appliedPayoutId: payoutId,
              appliedAt: new Date(),
            },
          });
          remainingCommissionToOffset -= debitCents;
          totalAdjustedCents += debitCents;
        }
      }

      const netPaidCents = Math.max(0, totalCommissionCents - totalAdjustedCents);

      // Atualizar comissões para PAID
      await tx.creditCommission.updateMany({
        where: { id: { in: ids } },
        data: {
          status: 'PAID',
          paidAt: new Date(),
          paidByUserId: authorId,
          payoutId,
          paidMethod: paymentMethod,
          paidReceiptUrl: receiptUrl,
          paidNotes: notes,
        },
      });

      return {
        payoutId,
        grossCents: totalCommissionCents,
        adjustedCents: totalAdjustedCents,
        netPaidCents,
        count: ids.length,
      };
    });

    res.json({
      success: true,
      payoutId: result.payoutId,
      grossAmount: Number((result.grossCents / 100).toFixed(2)),
      adjustedAmount: Number((result.adjustedCents / 100).toFixed(2)),
      netPaidAmount: Number((result.netPaidCents / 100).toFixed(2)),
      commissionsPaidCount: result.count,
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({ error: error.message, code: error.code });
      return;
    }
    console.error('Error paying credit commissions:', error);
    res.status(500).json({ error: error.message || 'Erro ao registrar pagamento de comissões' });
  }
}

router.post('/commissions/pay', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('comissoes'), handlePayCreditCommissions);

/**
 * POST /api/credit/commissions/:id/pay
 * Rota compatível com chamada unitária do mobile (sem re-dispatch recursivo)
 */
router.post('/commissions/:id/pay', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  const companyId = req.user?.companyId;
  if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
    res.status(403).json({ error: 'Empresa não identificada' });
    return;
  }
  const commission = await prisma.creditCommission.findFirst({
    where: {
      id: req.params.id as string,
      ...(companyId ? { companyId } : {}),
    },
  });
  if (!commission) {
    res.status(404).json({ error: 'Comissão não encontrada' });
    return;
  }
  req.body = {
    ...(req.body || {}),
    sellerId: commission.sellerId,
    commissionIds: [commission.id],
  };
  await handlePayCreditCommissions(req, res);
});

/**
 * =========================================================================
 * ENDPOINTS DO FECHAMENTO MENSAL DO CREDIÁRIO (10% DAS PARCELAS)
 * =========================================================================
 */

/**
 * GET /api/credit/closing-config
 * Retorna a configuração de datas do fechamento (Data de Início, Data de Término e Data de Pagamento ao Vendedor)
 */
router.get('/closing-config', authenticateToken, requireCreditAccess, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const schedule = await getCompanyClosingSchedule(companyId);
    res.json({
      startDate: schedule.startDate,
      endDate: schedule.displayEndDate,
      payoutDate: schedule.payoutDate,
      isConfigured: schedule.isConfigured,
    });
  } catch (error: any) {
    console.error('Error fetching credit closing config:', error);
    res.status(500).json({ error: error.message || 'Erro ao carregar configuração de datas do fechamento' });
  }
});

/**
 * PUT /api/credit/closing-config
 * Atualiza a configuração de datas de início, término da contabilização do fechamento e data de pagamento ao vendedor (Admin)
 */
router.put('/closing-config', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const { startDate, endDate, payoutDate } = req.body;
    if (!startDate || !endDate || !payoutDate) {
      res.status(400).json({
        error: 'Informe a Data de Início, Data de Término do fechamento e a Data para Pagar o Vendedor.',
      });
      return;
    }

    const parsedStart = toBrtStartOfDay(startDate);
    const parsedEnd = toBrtStartOfDay(endDate);
    const parsedPayout = toBrtStartOfDay(payoutDate);

    if (isNaN(parsedStart.getTime()) || isNaN(parsedEnd.getTime()) || isNaN(parsedPayout.getTime())) {
      res.status(400).json({ error: 'Formato de data inválido.' });
      return;
    }

    if (parsedEnd.getTime() < parsedStart.getTime()) {
      res.status(400).json({ error: 'A Data de Término não pode ser anterior à Data de Início.' });
      return;
    }

    await prisma.company.update({
      where: { id: companyId },
      data: {
        creditClosingStartDate: parsedStart,
        creditClosingEndDate: parsedEnd,
        creditClosingPayoutDate: parsedPayout,
      },
    });

    // Atualiza também fechamentos abertos/atuais que ainda não foram quitados se pertencerem à competência da data de início
    const targetComp = getCompetenceForDate(parsedStart);
    await prisma.monthlyCreditClosing.updateMany({
      where: {
        companyId,
        competence: targetComp,
        status: { in: ['CLOSED', 'PARTIALLY_PAID'] },
      },
      data: {
        startDate: parsedStart,
        endDate: parsedEnd,
        payoutDate: parsedPayout,
      },
    });

    res.json({
      success: true,
      startDate: parsedStart,
      endDate: parsedEnd,
      payoutDate: parsedPayout,
      isConfigured: true,
    });
  } catch (error: any) {
    console.error('Error updating credit closing config:', error);
    res.status(500).json({ error: error.message || 'Erro ao salvar configuração de datas do fechamento' });
  }
});

/**
 * GET /api/credit/monthly-closings
 * Lista fechamentos mensais por competência e vendedor
 * Admin vê de todos os vendedores; Vendedor comum só vê os próprios
 */
router.get('/monthly-closings', authenticateToken, requireCreditAccess, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId && req.user?.role !== 'SUPER_ADMIN') {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const isAdmin = isUserAdmin(req);
    const { competence, sellerId: querySellerId, status } = req.query as {
      competence?: string;
      sellerId?: string;
      status?: string;
    };

    if (!isAdmin && querySellerId && querySellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: você só pode consultar seus próprios fechamentos' });
      return;
    }

    const effectiveSellerId = isAdmin ? (querySellerId || undefined) : req.user?.id;

    const where: any = {
      ...(companyId ? { companyId } : {}),
      ...(effectiveSellerId ? { sellerId: effectiveSellerId } : {}),
      ...(competence ? { competence } : {}),
      ...(status ? { status } : {}),
    };

    const schedule = companyId ? await getCompanyClosingSchedule(companyId) : null;

    const closings = await prisma.monthlyCreditClosing.findMany({
      where,
      orderBy: [{ competence: 'desc' }, { createdAt: 'desc' }],
      include: {
        seller: {
          select: { id: true, name: true, email: true, active: true },
        },
        payouts: {
          orderBy: { paidAt: 'desc' },
        },
      },
    });

    res.json({
      closingConfig: schedule
        ? {
            startDate: schedule.startDate,
            endDate: schedule.displayEndDate,
            payoutDate: schedule.payoutDate,
            isConfigured: schedule.isConfigured,
          }
        : null,
      closings: closings.map((c) => ({
        id: c.id,
        competence: c.competence,
        status: c.status,
        sellerId: c.sellerId,
        sellerName: c.seller.name,
        sellerActive: c.seller.active,
        startDate: c.startDate,
        endDate: c.endDate,
        payoutDate: (c as any).payoutDate || schedule?.payoutDate || null,
        totalPrincipalReceived: Number((c.totalPrincipalReceivedCents / 100).toFixed(2)),
        totalCommission: Number((c.totalCommissionCents / 100).toFixed(2)),
        adjustments: Number((c.adjustmentsCents / 100).toFixed(2)),
        netCommission: Number((c.netCommissionCents / 100).toFixed(2)),
        paidAmount: Number((c.paidAmountCents / 100).toFixed(2)),
        remainingBalance: Number((c.remainingBalanceCents / 100).toFixed(2)),
        itemsCount: c.itemsCount,
        calculatedAt: c.calculatedAt,
        notes: c.notes,
        payoutsCount: c.payouts.length,
      })),
    });
  } catch (error: any) {
    console.error('Error fetching monthly credit closings:', error);
    res.status(500).json({ error: error.message || 'Erro ao listar fechamentos mensais' });
  }
});

/**
 * GET /api/credit/monthly-closings/:id
 * Detalhes de um fechamento mensal com suas comissões, ajustes e pagamentos
 */
router.get('/monthly-closings/:id', authenticateToken, requireCreditAccess, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const closingId = req.params.id as string;

    const closing = await prisma.monthlyCreditClosing.findFirst({
      where: {
        id: closingId,
        ...(companyId ? { companyId } : {}),
      },
      include: {
        seller: { select: { id: true, name: true, email: true } },
        payouts: {
          orderBy: { paidAt: 'desc' },
          include: { author: { select: { id: true, name: true } } },
        },
        commissions: {
          orderBy: { createdAt: 'asc' },
          include: {
            payment: {
              include: {
                agreement: {
                  select: {
                    id: true,
                    buyerName: true,
                    client: { select: { id: true, name: true, sequenceNumber: true } },
                  },
                },
              },
            },
          },
        },
        adjustments: {
          orderBy: { createdAt: 'asc' },
        },
      },
    });

    if (!closing) {
      res.status(404).json({ error: 'Fechamento mensal não encontrado' });
      return;
    }

    const isAdmin = isUserAdmin(req);
    if (!isAdmin && closing.sellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: fechamento pertence a outro vendedor' });
      return;
    }

    res.json({
      closing: {
        id: closing.id,
        competence: closing.competence,
        status: closing.status,
        seller: closing.seller,
        startDate: closing.startDate,
        endDate: closing.endDate,
        totalPrincipalReceived: Number((closing.totalPrincipalReceivedCents / 100).toFixed(2)),
        totalCommission: Number((closing.totalCommissionCents / 100).toFixed(2)),
        adjustmentsAmount: Number((closing.adjustmentsCents / 100).toFixed(2)),
        netCommission: Number((closing.netCommissionCents / 100).toFixed(2)),
        paidAmount: Number((closing.paidAmountCents / 100).toFixed(2)),
        remainingBalance: Number((closing.remainingBalanceCents / 100).toFixed(2)),
        itemsCount: closing.itemsCount,
        calculatedAt: closing.calculatedAt,
        notes: closing.notes,
        payouts: closing.payouts.map((p) => ({
          id: p.id,
          amount: Number((p.amountCents / 100).toFixed(2)),
          paymentMethod: p.paymentMethod,
          receiptUrl: p.receiptUrl,
          notes: p.notes,
          paidAt: p.paidAt,
          authorName: p.author?.name || 'Administrador',
        })),
        commissions: closing.commissions.map((c) => ({
          id: c.id,
          type: c.type,
          amount: Number((c.amountCents / 100).toFixed(2)),
          status: c.status,
          rate: (c as any).rate ?? 0.10,
          createdAt: c.createdAt,
          buyerName: c.payment?.agreement?.buyerName || c.payment?.agreement?.client?.name || 'Cliente',
          agreementId: c.agreementId,
        })),
        adjustments: closing.adjustments.map((a) => ({
          id: a.id,
          amount: Number((a.amountCents / 100).toFixed(2)),
          reason: a.reason,
          status: a.status,
          createdAt: a.createdAt,
        })),
      },
    });
  } catch (error: any) {
    console.error('Error fetching monthly closing detail:', error);
    res.status(500).json({ error: error.message || 'Erro ao obter detalhes do fechamento' });
  }
});

/**
 * POST /api/credit/monthly-closings/process
 * Executa ou recupera a apuração formal de competência encerrada para um vendedor
 * Exclusivo Admin / Supervisor
 */
router.post('/monthly-closings/process', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const { sellerId, competence, notes, startDate, endDate, payoutDate } = req.body;
    if (!sellerId || !competence) {
      res.status(400).json({ error: 'sellerId e competence (YYYY-MM) são obrigatórios' });
      return;
    }

    const result = await processMonthlyCreditClosing({
      companyId,
      sellerId,
      competence: String(competence).trim(),
      closedByUserId: req.user?.id,
      notes,
      customStartDate: startDate,
      customEndDate: endDate,
      customPayoutDate: payoutDate,
    });

    const closing = result.closing!;
    res.json({
      success: true,
      created: result.created,
      closing: {
        id: closing.id,
        competence: closing.competence,
        status: closing.status,
        startDate: closing.startDate,
        endDate: closing.endDate,
        payoutDate: (closing as any).payoutDate || null,
        totalPrincipalReceived: Number((closing.totalPrincipalReceivedCents / 100).toFixed(2)),
        totalCommission: Number((closing.totalCommissionCents / 100).toFixed(2)),
        adjustments: Number((closing.adjustmentsCents / 100).toFixed(2)),
        netCommission: Number((closing.netCommissionCents / 100).toFixed(2)),
        paidAmount: Number((closing.paidAmountCents / 100).toFixed(2)),
        remainingBalance: Number((closing.remainingBalanceCents / 100).toFixed(2)),
        itemsCount: closing.itemsCount,
      },
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({ error: error.message, code: error.code });
      return;
    }
    console.error('Error processing monthly credit closing:', error);
    res.status(500).json({ error: error.message || 'Erro ao processar fechamento mensal' });
  }
});

/**
 * POST /api/credit/monthly-closings/:id/payout
 * Registra acerto (parcial ou integral) do fechamento mensal de comissão
 * Exclusivo Admin / Supervisor. Suporta chave de idempotência persistente.
 */
router.post('/monthly-closings/:id/payout', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('comissoes'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const authorId = req.user?.id;
    if (!companyId || !authorId) {
      res.status(403).json({ error: 'Empresa ou usuário não identificado' });
      return;
    }

    const closingId = req.params.id as string;
    const { amount, amountCents: bodyAmountCents, paymentMethod = 'PIX', receiptUrl, notes, idempotencyKey } = req.body;

    const amountCents = typeof bodyAmountCents === 'number'
      ? bodyAmountCents
      : (typeof amount === 'number' ? Math.round(amount * 100) : NaN);

    if (isNaN(amountCents) || amountCents <= 0) {
      res.status(400).json({ error: 'Informe um valor de pagamento válido maior que zero' });
      return;
    }

    const result = await recordMonthlyCreditPayout({
      companyId,
      closingId,
      amountCents,
      paymentMethod,
      receiptUrl,
      notes,
      authorId,
      idempotencyKey,
    });

    res.json({
      success: true,
      idempotentReplay: result.idempotentReplay,
      payout: {
        id: result.payout.id,
        amount: Number((result.payout.amountCents / 100).toFixed(2)),
        paymentMethod: result.payout.paymentMethod,
        paidAt: result.payout.paidAt,
      },
      closing: {
        id: result.closing?.id || closingId,
        status: result.closing?.status,
        paidAmount: Number(((result.closing?.paidAmountCents || 0) / 100).toFixed(2)),
        remainingBalance: Number(((result.closing?.remainingBalanceCents || 0) / 100).toFixed(2)),
      },
    });
  } catch (error: any) {
    if (error?.status && error?.message) {
      res.status(error.status).json({ error: error.message, code: error.code });
      return;
    }
    console.error('Error recording monthly closing payout:', error);
    res.status(500).json({ error: error.message || 'Erro ao registrar acerto mensal' });
  }
});

/**
 * GET /api/credit/seller/four-states
 * Retorna os 4 estados visíveis da comissão do crediário:
 * 1. Prevista / Futura
 * 2. Acumulada no Mês Aberto
 * 3. Mês Fechado — A Pagar
 * 4. Parcialmente Paga / Paga
 */
router.get('/seller/four-states', authenticateToken, requireCreditAccess, requireCompanyFeature('crediario'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId || (req.query.companyId as string);
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const isAdmin = isUserAdmin(req);
    const { sellerId: querySellerId } = req.query as { sellerId?: string };

    if (!isAdmin && querySellerId && querySellerId !== req.user?.id) {
      res.status(403).json({ error: 'Acesso negado: vendedor só pode consultar seus próprios estados de comissão' });
      return;
    }

    const effectiveSellerId = (isAdmin && querySellerId) ? querySellerId : req.user?.id;
    if (!effectiveSellerId) {
      res.status(400).json({ error: 'Vendedor não identificado' });
      return;
    }

    const data = await getSellerFourCommissionStates(companyId, effectiveSellerId);
    res.json(data);
  } catch (error: any) {
    console.error('Error fetching four commission states:', error);
    res.status(500).json({ error: error.message || 'Erro ao consultar estados de comissão' });
  }
});

/**
 * =========================================================================
 * ENDPOINTS DE INTEGRAÇÃO ASAAS
 * =========================================================================
 */

/**
 * GET /api/credit/asaas/config
 * Retorna configuração atual do Asaas (modo, webhook token)
 */
router.get('/asaas/config', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('boletosAsaas'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }
    const config = await getCompanyAsaasConfig(companyId);
    res.json({
      mode: config.mode,
      hasApiKey: Boolean(config.apiKey),
      hasWebhookToken: Boolean(config.webhookToken),
    });
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

/**
 * POST /api/credit/asaas/config
 * Atualiza modo e chaves do Asaas para a empresa
 */
router.post('/asaas/config', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('boletosAsaas'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    if (!companyId) {
      res.status(403).json({ error: 'Empresa não identificada' });
      return;
    }

    const { mode, apiKey, webhookToken } = req.body;
    if (!['DISABLED', 'SANDBOX', 'PRODUCTION'].includes(mode)) {
      res.status(400).json({ error: 'Modo inválido. Opções: DISABLED, SANDBOX, PRODUCTION' });
      return;
    }

    if (mode === 'PRODUCTION') {
      res.status(403).json({
        error: 'Habilitação de PRODUÇÃO bloqueada na rota legada. Utilize a Central de Integrações com autenticação reforçada e autorização financeira explícita.',
      });
      return;
    }

    const centralGoverned = await prisma.companyIntegration.findFirst({
      where: { companyId, category: 'PAYMENT_GATEWAY' },
      select: { id: true },
    });
    if (centralGoverned) {
      res.status(409).json({
        error: 'Esta empresa já é governada pela Central de Integrações. Gerencie o Asaas exclusivamente pelo Painel do Proprietário.',
      });
      return;
    }

    const updated = await prisma.asaasConfig.upsert({
      where: { companyId },
      create: {
        companyId,
        mode,
        apiKey: apiKey ? String(apiKey).trim() : null,
        webhookToken: webhookToken ? String(webhookToken).trim() : null,
      },
      update: {
        mode,
        ...(apiKey !== undefined ? { apiKey: apiKey ? String(apiKey).trim() : null } : {}),
        ...(webhookToken !== undefined ? { webhookToken: webhookToken ? String(webhookToken).trim() : null } : {}),
      },
    });

    res.json({
      success: true,
      mode: updated.mode,
      hasApiKey: Boolean(updated.apiKey),
      hasWebhookToken: Boolean(updated.webhookToken),
    });
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

/**
 * POST /api/credit/agreements/:id/emit-asaas
 * Emissão sob demanda de cobranças bancárias no Asaas para um contrato (Admin)
 */
const activeAsaasEmissions = new Set<string>();

router.post('/agreements/:id/emit-asaas', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('boletosAsaas'), async (req: AuthRequest, res: Response) => {
  const agreementId = req.params.id as string;
  const companyId = req.user?.companyId;
  if (!companyId) {
    res.status(403).json({ error: 'Empresa não identificada' });
    return;
  }

  const emissionLockKey = `${companyId}:${agreementId}`;
  if (activeAsaasEmissions.has(emissionLockKey)) {
    res.status(409).json({ error: 'Já existe uma emissão de boletos em andamento para este contrato. Aguarde alguns segundos.' });
    return;
  }
  activeAsaasEmissions.add(emissionLockKey);

  try {

    const config = await getCompanyAsaasConfig(companyId);
    if (config.mode === 'DISABLED') {
      res.status(400).json({ error: 'Integração bancária com Asaas está DESATIVADA nesta empresa. Ative o modo SANDBOX ou PRODUCTION nas configurações.' });
      return;
    }

    const agreement = await prisma.creditAgreement.findFirst({
      where: { id: agreementId, companyId },
      include: {
        installments: {
          where: { status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] } },
          orderBy: { installmentNumber: 'asc' },
          include: { asaasCharge: true },
        },
      },
    });

    if (!agreement) {
      res.status(404).json({ error: 'Contrato não encontrado' });
      return;
    }

    // 1. Sincronizar cliente no Asaas
    const customerExternalId = await syncAsaasCustomer(companyId, {
      name: agreement.buyerName,
      cpfCnpj: agreement.buyerCpf,
      address: agreement.street,
      addressNumber: agreement.number,
      province: agreement.neighborhood,
      city: agreement.city,
      state: agreement.state,
      postalCode: agreement.cep,
      externalReference: agreement.clientId,
    });

    // 2. Criar cobranças para parcelas não pagas que ainda não tenham cobrança externa
    const emittedCharges: any[] = [];

    for (const inst of agreement.installments) {
      if (inst.asaasCharge) {
        emittedCharges.push(inst.asaasCharge);
        continue;
      }

      const unpaidCents = inst.amountCents - inst.paidCents;
      const chargeRes = await createAsaasChargeForInstallment(companyId, {
        customerExternalId,
        billingType: 'UNDEFINED',
        value: unpaidCents / 100.0,
        dueDate: getBrtDateString(inst.dueDate),
        description: `Parcela ${inst.installmentNumber}/${agreement.installmentsCount} - Contrato ${agreement.buyerName}`,
        externalReference: inst.id,
      });

      const charge = await prisma.asaasCharge.create({
        data: {
          companyId,
          agreementId: agreement.id,
          installmentId: inst.id,
          externalId: chargeRes.externalId,
          customerExternalId,
          billingType: 'UNDEFINED',
          status: chargeRes.status,
          nominalValueCents: chargeRes.nominalValueCents,
          netValueCents: chargeRes.netValueCents,
          dueDate: inst.dueDate,
          bankSlipUrl: chargeRes.bankSlipUrl,
          invoiceUrl: chargeRes.invoiceUrl,
          identificationField: chargeRes.identificationField,
          pixQrCodeUrl: chargeRes.pixQrCodeUrl,
          pixPayload: chargeRes.pixPayload,
        },
      });

      emittedCharges.push(charge);
    }

    res.json({
      success: true,
      chargesCount: emittedCharges.length,
      charges: emittedCharges,
    });
  } catch (err: any) {
    console.error('Error emitting Asaas charges:', err);
    res.status(500).json({ error: err.message || 'Erro ao emitir cobranças no Asaas' });
  } finally {
    activeAsaasEmissions.delete(emissionLockKey);
  }
});

/**
 * GET /api/credit/asaas/duplicate-alerts
 * Alertas de conciliação / pagamento bancário duplicado após baixa manual
 */
router.get('/asaas/duplicate-alerts', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('boletosAsaas'), async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const alerts = await prisma.asaasDuplicatePaymentAlert.findMany({
      where: { ...(companyId ? { companyId } : {}), status: 'PENDING' },
      include: {
        agreement: { select: { buyerName: true, remainingPrincipalCents: true } },
        installment: { select: { installmentNumber: true, amountCents: true, dueDate: true } },
      },
      orderBy: { createdAt: 'desc' },
      take: Math.min(Math.max(Number(req.query.limit) || 500, 1), 1500),
      ...(Number(req.query.skip) > 0 ? { skip: Math.floor(Number(req.query.skip)) } : {}),
    });
    res.json(alerts);
  } catch (err: any) {
    res.status(500).json({ error: err.message });
  }
});

/**
 * POST /api/credit/asaas/duplicate-alerts/:id/resolve
 * Resolução manual pelo Admin: alocar na próxima parcela ou estornar/devolver
 */
router.post('/asaas/duplicate-alerts/:id/resolve', authenticateToken, requireAdminOrSupervisor, requireCompanyFeature('boletosAsaas'), async (req: AuthRequest, res: Response) => {
  try {
    const id = req.params.id as string;
    const { action, notes } = req.body; // 'ALLOCATE_NEXT' | 'REFUND'
    const companyId = req.user?.companyId;
    const authorId = req.user?.id;

    if (!companyId || !authorId) {
      res.status(403).json({ error: 'Empresa ou usuário não identificado' });
      return;
    }

    if (!['ALLOCATE_NEXT', 'REFUND'].includes(action)) {
      res.status(400).json({ error: 'Ação inválida. Use ALLOCATE_NEXT ou REFUND.' });
      return;
    }

    const alert = await prisma.asaasDuplicatePaymentAlert.findFirst({
      where: { id, companyId },
      include: {
        agreement: {
          include: {
            installments: {
              where: { status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] } },
              orderBy: { installmentNumber: 'asc' },
            },
          },
        },
        installment: true,
      },
    });

    if (!alert) {
      res.status(404).json({ error: 'Alerta de conciliação não encontrado para esta empresa' });
      return;
    }

    if (action === 'ALLOCATE_NEXT') {
      const result = await prisma.$transaction(async (tx) => {
        // Bloqueio pessimista no próprio alerta para evitar resoluções concorrentes simultâneas
        await tx.$queryRaw`SELECT id FROM "AsaasDuplicatePaymentAlert" WHERE id = ${alert.id} FOR UPDATE`;
        const freshAlert = await tx.asaasDuplicatePaymentAlert.findUniqueOrThrow({ where: { id: alert.id } });

        if (freshAlert.status !== 'PENDING') {
          throw { status: 400, message: `Alerta já se encontra com status ${freshAlert.status}` };
        }

        // Bloqueio pessimista no contrato
        await tx.$queryRaw`SELECT id FROM "CreditAgreement" WHERE id = ${freshAlert.agreementId} FOR UPDATE`;
        const freshAgreement = await tx.creditAgreement.findUniqueOrThrow({
          where: { id: freshAlert.agreementId },
          include: {
            installments: {
              where: { status: { in: ['PENDING', 'PARTIALLY_PAID', 'OVERDUE'] } },
              orderBy: { installmentNumber: 'asc' },
            },
          },
        });

        if (freshAgreement.installments.length === 0) {
          throw { status: 400, message: 'Não há parcelas em aberto no contrato para alocação' };
        }

        // Distribuir o pagamento entre as parcelas elegíveis até esgotar o valor
        let remainingToAllocate = freshAlert.amountCents;
        let totalAmortizedCents = 0;
        const allocationsToCreate: { installmentId: string; amountCents: number }[] = [];

        for (const inst of freshAgreement.installments) {
          if (remainingToAllocate <= 0) break;
          const unpaid = inst.amountCents - inst.paidCents;
          if (unpaid <= 0) continue;

          const allocated = Math.min(remainingToAllocate, unpaid);
          allocationsToCreate.push({ installmentId: inst.id, amountCents: allocated });
          remainingToAllocate -= allocated;
          totalAmortizedCents += allocated;
        }

        if (totalAmortizedCents === 0) {
          throw { status: 400, message: 'Nenhuma parcela disponível para amortização' };
        }

        const creditPayment = await tx.creditPayment.create({
          data: {
            agreementId: freshAgreement.id,
            companyId,
            amountCents: totalAmortizedCents,
            paymentMethod: 'ASAAS_DUPLICATE_ALLOCATION',
            receivedByRole: 'BANK',
            receiverUserId: freshAgreement.sellerId,
            destination: 'COMPANY_ACCOUNT',
            externalPaymentId: `${freshAlert.externalPaymentId}:allocated`,
            isAsaasSettled: true,
            settledAt: new Date(),
            notes: `Alocação de pagamento em duplicidade (${freshAlert.externalPaymentId}). ${notes || ''}`.trim(),
          },
        });

        for (const alloc of allocationsToCreate) {
          const inst = freshAgreement.installments.find((i) => i.id === alloc.installmentId)!;
          const newPaidCents = inst.paidCents + alloc.amountCents;
          const isFullyPaid = newPaidCents >= inst.amountCents;

          await tx.creditPaymentAllocation.create({
            data: {
              paymentId: creditPayment.id,
              installmentId: inst.id,
              allocatedCents: alloc.amountCents,
            },
          });

          await tx.creditInstallment.update({
            where: { id: inst.id },
            data: {
              paidCents: newPaidCents,
              status: isFullyPaid ? 'PAID' : 'PARTIALLY_PAID',
              paidAt: isFullyPaid ? new Date() : undefined,
            },
          });
        }

        // Atualizar saldo do contrato
        const newRemaining = Math.max(0, freshAgreement.remainingPrincipalCents - totalAmortizedCents);
        await tx.creditAgreement.update({
          where: { id: freshAgreement.id },
          data: {
            remainingPrincipalCents: newRemaining,
            paidPrincipalCents: freshAgreement.paidPrincipalCents + totalAmortizedCents,
            status: newRemaining === 0 ? 'SETTLED' : freshAgreement.status,
          },
        });

        // Gerar comissão sobre o principal efetivamente amortizado usando a taxa do contrato
        const instRate = freshAgreement.installmentCommissionRate ?? 0.10;
        const commissionCents = Math.round(totalAmortizedCents * instRate);
        if (commissionCents > 0) {
          await tx.creditCommission.create({
            data: {
              companyId,
              agreementId: freshAgreement.id,
              paymentId: creditPayment.id,
              sellerId: freshAgreement.sellerId,
              amountCents: commissionCents,
              type: 'INSTALLMENT',
              status: 'RELEASED',
            },
          });
        }

        // Qualquer excedente deve permanecer explicitamente registrado para conciliação/devolução
        let surplusAlertId: string | null = null;
        if (remainingToAllocate > 0) {
          const realBankPaymentId =
            freshAlert.bankPaymentId ||
            (freshAlert.externalPaymentId ? freshAlert.externalPaymentId.replace(/:surplus$/, '') : '');

          const surplusAlert = await tx.asaasDuplicatePaymentAlert.create({
            data: {
              companyId,
              agreementId: freshAgreement.id,
              installmentId: freshAlert.installmentId,
              externalPaymentId: `${freshAlert.externalPaymentId}:surplus`,
              bankPaymentId: realBankPaymentId,
              amountCents: remainingToAllocate,
              reason: `Excedente não amortizado de pagamento em duplicidade (${freshAlert.externalPaymentId}). Saldo do contrato esgotado.`,
              status: 'PENDING',
              notes: `Excedente de R$ ${(remainingToAllocate / 100).toFixed(2)} registrado para conciliação/devolução. Cobrança bancária real: ${realBankPaymentId}.`,
            },
          });
          surplusAlertId = surplusAlert.id;

          await tx.asaasDuplicatePaymentAlert.update({
            where: { id: freshAlert.id },
            data: {
              status: 'RESOLVED_ALLOCATED',
              resolvedAt: new Date(),
              resolvedByUserId: authorId,
              notes: `Amortizado R$ ${(totalAmortizedCents / 100).toFixed(2)}. Excedente de R$ ${(remainingToAllocate / 100).toFixed(2)} registrado em alerta residual (${surplusAlert.id}) para devolução/conciliação. ${notes ? notes.trim() : ''}`.trim(),
            },
          });
        } else {
          await tx.asaasDuplicatePaymentAlert.update({
            where: { id: freshAlert.id },
            data: {
              status: 'RESOLVED_ALLOCATED',
              resolvedAt: new Date(),
              resolvedByUserId: authorId,
              notes: notes ? String(notes).trim() : 'Alocado integralmente nas parcelas pendentes com sucesso',
            },
          });
        }

        return {
          totalAmortizedCents,
          surplusCents: remainingToAllocate,
          surplusAlertId,
          commissionCents,
        };
      });

      res.json({
        success: true,
        action: 'ALLOCATE_NEXT',
        status: 'RESOLVED_ALLOCATED',
        ...result,
      });
      return;
    }

    if (action === 'REFUND') {
      const asaasConfig = await getCompanyAsaasConfig(companyId);

      // Trava pessimista e releitura do alerta antes do estorno
      const { freshAlert, realBankPaymentId } = await prisma.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT id FROM "AsaasDuplicatePaymentAlert" WHERE id = ${alert.id} FOR UPDATE`;
        const reloaded = await tx.asaasDuplicatePaymentAlert.findUniqueOrThrow({ where: { id: alert.id } });
        if (reloaded.status !== 'PENDING' && reloaded.status !== 'REFUND_REQUESTED') {
          throw { status: 400, message: `Alerta já se encontra com status ${reloaded.status}` };
        }

        // Reconciliar identificador bancário real para alertas novos e legados
        let bankId = reloaded.bankPaymentId;
        if (!bankId) {
          const rawId = reloaded.externalPaymentId.replace(/:surplus$/, '');
          const linkedCharge = await tx.asaasCharge.findFirst({
            where: {
              companyId,
              OR: [
                { externalId: rawId },
                { externalId: reloaded.externalPaymentId },
                { installmentId: reloaded.installmentId },
              ],
            },
          });
          bankId = linkedCharge?.externalId || rawId;
        }

        await tx.asaasDuplicatePaymentAlert.update({
          where: { id: alert.id },
          data: {
            status: 'REFUND_PROCESSING',
            bankPaymentId: bankId,
            resolvedByUserId: authorId,
            notes: notes ? String(notes).trim() : 'Estorno bancário solicitado',
          },
        });

        return { freshAlert: reloaded, realBankPaymentId: bankId };
      });

      let refundStatus = 'REFUND_PROCESSING';
      if (asaasConfig.mode !== 'DISABLED') {
        try {
          const refundRes = await refundAsaasPayment(
            companyId,
            realBankPaymentId,
            freshAlert.amountCents / 100.0,
            notes
          );
          if (refundRes?.status === 'REFUNDED') {
            refundStatus = 'REFUNDED';
            await prisma.asaasDuplicatePaymentAlert.update({
              where: { id: alert.id },
              data: {
                status: 'REFUNDED',
                resolvedAt: new Date(),
              },
            });
          }
        } catch (refundErr: any) {
          console.error('[Asaas Refund] Erro ao solicitar estorno no Asaas:', refundErr);
          res.status(502).json({ error: `Falha ao processar estorno no Asaas: ${refundErr.message}` });
          return;
        }
      }

      res.json({
        success: true,
        action: 'REFUND',
        status: refundStatus,
        bankPaymentId: realBankPaymentId,
        refundAmountCents: freshAlert.amountCents,
      });
      return;
    }
  } catch (err: any) {
    if (err?.status && err?.message) {
      return res.status(err.status).json({ error: err.message });
    }
    res.status(500).json({ error: err.message || 'Erro ao resolver alerta' });
  }
});

/**
 * POST /api/credit/webhooks/asaas
 * Webhook oficial do Asaas com autenticação estrita, trava pessimista,
 * releitura de saldos atualizados dentro da transação e máquina de estados idempotente
 */
router.post('/webhooks/asaas', webhookRateLimiter, async (req, res) => {
  const tokenHeader = (req.headers['asaas-access-token'] || req.headers['asaas-webhook-token']) as string | undefined;
  const result = await processAsaasWebhookEvent({
    tokenHeader,
    rawPayload: req.body,
    reqIp: (req.ip || req.socket.remoteAddress || 'unknown') as string,
  });
  return res.status(result.status).json(result.body);
});

/**
 * PATCH /api/credit/agreements/:id/contact-phone
 * Atualiza telefone de contato da ficha vinculada a contrato de crediário (restrito a Admin/Supervisor),
 * gravando trilha de auditoria mascarada e encaminhamento de revisão administrativa.
 */
router.patch(
  '/agreements/:id/contact-phone',
  authenticateToken,
  requireAdminOrSupervisor,
  requireCompanyFeature('crediario'),
  async (req: AuthRequest, res: Response) => {
    try {
      const agreementId = String(req.params.id || '').trim();
      const companyId = req.user?.companyId;
      const authorId = req.user?.id;
      if (!companyId || !authorId) {
        return res.status(403).json({ error: 'Empresa ou usuário não identificado' });
      }

      const { phone1, phone2, reason } = req.body;
      if (!phone1 && phone2 === undefined) {
        return res.status(400).json({ error: 'Informe ao menos um telefone para atualização.' });
      }
      if (!reason || String(reason).trim().length < 5) {
        return res
          .status(400)
          .json({ error: 'Justificativa da alteração de telefone é obrigatória (mínimo 5 caracteres).' });
      }

      const agreement = await prisma.creditAgreement.findFirst({
        where: { id: agreementId, companyId },
        include: { client: true },
      });
      if (!agreement) {
        return res.status(404).json({ error: 'Contrato de crediário não encontrado.' });
      }

      const prevPhone1 = agreement.client.phone1;
      const prevPhone2 = agreement.client.phone2;
      const nextPhone1 = phone1 !== undefined ? String(phone1).trim() : prevPhone1;
      const nextPhone2 = phone2 !== undefined ? (phone2 ? String(phone2).trim() : null) : prevPhone2;

      const updatedClient = await prisma.client.update({
        where: { id: agreement.clientId },
        data: {
          phone1: nextPhone1,
          phone2: nextPhone2,
        },
      });

      const ref =
        agreement.client.visibleCode ||
        agreement.client.sequenceNumber ||
        `CRD-${agreement.id.slice(0, 8).toUpperCase()}`;

      await recordOperationalAuditEvent({
        companyId,
        category: 'BUYER_PHONE',
        action: 'CREDIT_BUYER_PHONE_UPDATED',
        entityType: 'CREDIT_AGREEMENT',
        entityReference: ref,
        entityId: agreement.id,
        previousValues: { phone1: prevPhone1, phone2: prevPhone2, buyerCpf: agreement.buyerCpf },
        newValues: { phone1: updatedClient.phone1, phone2: updatedClient.phone2, buyerCpf: agreement.buyerCpf },
        reason: String(reason).trim(),
        authorUserId: authorId,
        authorName: req.user?.name || 'Administrador',
        authorRole: req.user?.role || null,
        ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        reviewAlert: {
          alertType: 'BUYER_PHONE_POST_SALE_CHANGE',
          severity: 'ATTENTION',
          summary:
            'Atualização de telefone do comprador em contrato ativo encaminhada para conferência administrativa.',
          details: {
            previousPhone1: prevPhone1,
            newPhone1: updatedClient.phone1,
          },
        },
      });

      return res.json({
        success: true,
        clientId: updatedClient.id,
        phone1: updatedClient.phone1,
        phone2: updatedClient.phone2,
      });
    } catch (error) {
      console.error('Erro ao atualizar telefone em contrato de crediário:', error);
      return res.status(500).json({ error: 'Erro interno ao atualizar telefone.' });
    }
  }
);

// ============================================================================
// ETAPA 5 · NEGATIVAÇÃO SERASA (SANDBOX ESTRITO, STJ SÚMULAS 359 & 548)
// ============================================================================

async function requireOwnCompanyAdminForSerasa(
  req: AuthRequest,
  res: Response
): Promise<{
  companyId: string;
  userId: string;
  userName: string;
  userRole: string;
} | null> {
  const companyId = req.user?.companyId;
  const userId = req.user?.id;
  const userRole = req.user?.role || '';

  if (!userId || !companyId) {
    res.status(401).json({ error: 'Usuário ou empresa não identificado.' });
    return null;
  }

  if (!['COMPANY_ADMIN', 'ADMIN', 'SUPER_ADMIN'].includes(userRole)) {
    res.status(403).json({
      error:
        'Acesso negado: operações de negativação Serasa são exclusivas do Admin da própria empresa.',
      code: 'SERASA_ADMIN_ONLY',
    });
    return null;
  }

  const dbUser = await prisma.user.findUnique({
    where: { id: userId },
    select: { id: true, name: true, companyId: true, sellerBlocked: true, role: true },
  });
  if (!dbUser || dbUser.sellerBlocked) {
    res.status(403).json({
      error: 'Administrador bloqueado ou inativo não pode operar o módulo Serasa.',
      code: 'ADMIN_BLOCKED',
    });
    return null;
  }
  if (dbUser.role !== 'SUPER_ADMIN' && dbUser.companyId !== companyId) {
    res.status(403).json({ error: 'Divergência de empresa autorizada para operação Serasa.' });
    return null;
  }

  return {
    companyId,
    userId: dbUser.id,
    userName: dbUser.name || req.user?.name || 'Administrador',
    userRole: dbUser.role,
  };
}

/**
 * GET /api/credit/serasa/agreements
 * Lista contratos da empresa por estado Serasa (7 estados explícitos + INELEGIVEL) em Sandbox.
 */
router.get(
  '/serasa/agreements',
  authenticateToken,
  requireCreditAccess,
  requireCompanyFeature('serasa'),
  async (req: AuthRequest, res: Response) => {
    try {
      const adminCtx = await requireOwnCompanyAdminForSerasa(req, res);
      if (!adminCtx) return;

      const status = typeof req.query.status === 'string' ? req.query.status : undefined;
      const search = typeof req.query.search === 'string' ? req.query.search : undefined;
      const data = await listSerasaAgreements(adminCtx.companyId, { status, search });
      return res.json(data);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.message,
          ...(error.code ? { code: error.code } : {}),
        });
      }
      console.error('Erro ao listar contratos Serasa:', error);
      return res.status(500).json({ error: 'Erro interno ao listar painel Serasa.' });
    }
  }
);

/**
 * GET /api/credit/agreements/:id/serasa
 * Diagnóstico detalhado de elegibilidade (30d+, venda contratada, QR), dupla conferência de saldo e histórico Serasa.
 */
router.get(
  '/agreements/:id/serasa',
  authenticateToken,
  requireCreditAccess,
  requireCompanyFeature('serasa'),
  async (req: AuthRequest, res: Response) => {
    try {
      const adminCtx = await requireOwnCompanyAdminForSerasa(req, res);
      if (!adminCtx) return;

      const agreementId = String(req.params.id);
      const data = await getAgreementSerasaDetails(adminCtx.companyId, agreementId);
      return res.json(data);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.message,
          ...(error.code ? { code: error.code } : {}),
        });
      }
      console.error('Erro ao consultar detalhes Serasa do contrato:', error);
      return res.status(500).json({ error: 'Erro interno ao consultar detalhes Serasa.' });
    }
  }
);

/**
 * POST /api/credit/agreements/:id/serasa/request
 * Solicita negativação Serasa exclusivamente em SANDBOX (403 em PRODUCTION) com dupla conferência e idempotência.
 */
router.post(
  '/agreements/:id/serasa/request',
  authenticateToken,
  requireCreditAccess,
  requireCompanyFeature('serasa'),
  async (req: AuthRequest, res: Response) => {
    try {
      const adminCtx = await requireOwnCompanyAdminForSerasa(req, res);
      if (!adminCtx) return;

      const agreementId = String(req.params.id);
      const idempotencyKey =
        req.body?.idempotencyKey || (req.headers['idempotency-key'] as string | undefined) || '';
      const requestedEnvironment = req.body?.environment || req.body?.requestedEnvironment || 'SANDBOX';
      const reason = req.body?.reason || req.body?.notes || '';
      const notes = req.body?.notes || null;

      const result = await requestSerasaNegativation({
        companyId: adminCtx.companyId,
        agreementId,
        requestedEnvironment,
        requestedByUserId: adminCtx.userId,
        requestedByName: adminCtx.userName,
        requestedByRole: adminCtx.userRole,
        reason,
        idempotencyKey: String(idempotencyKey),
        notes,
        ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
      });

      return res.status(result.statusCode).json({
        success: true,
        idempotentReplay: result.idempotentReplay,
        record: result.record,
        status: result.record.status,
        environment: result.record.environment,
        productionLocked: true,
      });
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.message,
          ...(error.code ? { code: error.code } : {}),
          ...(error.details ? { details: error.details } : {}),
        });
      }
      console.error('Erro ao solicitar negativação Serasa:', error);
      return res.status(500).json({ error: 'Erro interno ao processar solicitação Serasa.' });
    }
  }
);

/**
 * POST /api/credit/agreements/:id/serasa/:recordId/transition
 * Avança/atualiza o estado de uma negativação: EM_ANDAMENTO, NEGATIVACAO_CONFIRMADA, RECUSA ou CANCELAMENTO.
 */
router.post(
  '/agreements/:id/serasa/:recordId/transition',
  authenticateToken,
  requireCreditAccess,
  requireCompanyFeature('serasa'),
  async (req: AuthRequest, res: Response) => {
    try {
      const adminCtx = await requireOwnCompanyAdminForSerasa(req, res);
      if (!adminCtx) return;

      const agreementId = String(req.params.id);
      const recordId = String(req.params.recordId);
      const targetStatus = String(req.body?.targetStatus || '').trim().toUpperCase();
      const allowedTargets = ['EM_ANDAMENTO', 'NEGATIVACAO_CONFIRMADA', 'RECUSA', 'CANCELAMENTO'];
      if (!allowedTargets.includes(targetStatus)) {
        return res.status(400).json({
          error: `targetStatus inválido. Utilize: ${allowedTargets.join(', ')}.`,
          code: 'INVALID_TARGET_STATUS',
        });
      }

      const idempotencyKey =
        req.body?.idempotencyKey || (req.headers['idempotency-key'] as string | undefined) || '';
      const reason = req.body?.reason || '';

      const result = await transitionSerasaNegativationRecord({
        companyId: adminCtx.companyId,
        agreementId,
        recordId,
        targetStatus: targetStatus as any,
        actorUserId: adminCtx.userId,
        actorName: adminCtx.userName,
        actorRole: adminCtx.userRole,
        reason,
        idempotencyKey: String(idempotencyKey),
        priorNotificationConfirmedAt: req.body?.priorNotificationConfirmedAt || null,
        confirmedBySource: req.body?.confirmedBySource || null,
        ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
      });

      return res.status(result.statusCode).json({
        success: true,
        idempotentReplay: result.idempotentReplay,
        communicationPending: result.communicationPending,
        record: result.record,
      });
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.message,
          ...(error.code ? { code: error.code } : {}),
        });
      }
      console.error('Erro na transição de estado Serasa:', error);
      return res.status(500).json({ error: 'Erro interno na transição de estado Serasa.' });
    }
  }
);

/**
 * POST /api/credit/agreements/:id/serasa/:recordId/retry-removal
 * Reprocessa de forma idempotente a comunicação pendente (PAGAMENTO_REGISTRADO_COMUNICACAO_PENDENTE -> CANCELAMENTO).
 */
router.post(
  '/agreements/:id/serasa/:recordId/retry-removal',
  authenticateToken,
  requireCreditAccess,
  requireCompanyFeature('serasa'),
  async (req: AuthRequest, res: Response) => {
    try {
      const adminCtx = await requireOwnCompanyAdminForSerasa(req, res);
      if (!adminCtx) return;

      const agreementId = String(req.params.id);
      const recordId = String(req.params.recordId);
      const idempotencyKey =
        req.body?.idempotencyKey || (req.headers['idempotency-key'] as string | undefined) || '';
      const reason =
        req.body?.reason || 'Reprocessamento manual da baixa Serasa após quitação/renegociação (Súmula 548 STJ).';

      const result = await transitionSerasaNegativationRecord({
        companyId: adminCtx.companyId,
        agreementId,
        recordId,
        targetStatus: 'CANCELAMENTO',
        actorUserId: adminCtx.userId,
        actorName: adminCtx.userName,
        actorRole: adminCtx.userRole,
        reason,
        idempotencyKey: String(idempotencyKey),
        ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
      });

      return res.status(result.statusCode).json({
        success: true,
        idempotentReplay: result.idempotentReplay,
        communicationPending: result.communicationPending,
        record: result.record,
      });
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.message,
          ...(error.code ? { code: error.code } : {}),
        });
      }
      console.error('Erro ao reprocessar baixa Serasa:', error);
      return res.status(500).json({ error: 'Erro interno ao reprocessar baixa Serasa.' });
    }
  }
);

export default router;
