import crypto from 'crypto';
import { Prisma } from '@prisma/client';
import { prisma } from './prisma';
import { recordOperationalAuditEvent } from './operationalAuditService';
import {
  archiveFinancialPdf,
  formatBrlFromCents,
} from './financialPdfArchiveService';

export type AdvanceProfileRole = 'SELLER' | 'PHOTOGRAPHER' | 'STAFF';

export const VALID_ADVANCE_CATEGORIES = [
  'CLOSING_SHORTFALL',
  'PERSONAL_ADVANCE',
  'ROUTE_ADVANCE',
  'ADJUSTMENT_DIVERGENCE',
  'TRIP_EVENT_ADVANCE',
  'ROUTE_EXPENSE',
  'SALARY_ADVANCE',
  'CASH_DRAWER_WITHDRAWAL',
  'SALARY_PAYROLL_DEDUCTION',
  'SETTLEMENT',
] as const;

export const ADVANCE_CATEGORY_LABELS_PT: Record<string, string> = {
  CLOSING_SHORTFALL: 'Pendencia de Fechamento',
  PERSONAL_ADVANCE: 'Vale Pessoal / Emprestimo',
  ROUTE_ADVANCE: 'Adiantamento de Rota / Viagem',
  ADJUSTMENT_DIVERGENCE: 'Divergencia / Estorno / Ajuste',
  TRIP_EVENT_ADVANCE: 'Adiantamento Viagem / Evento',
  ROUTE_EXPENSE: 'Despesa / Custeio em Rota',
  SALARY_ADVANCE: 'Vale / Adiantamento Salarial',
  CASH_DRAWER_WITHDRAWAL: 'Retirada de Caixa em Rota (Especie)',
  SALARY_PAYROLL_DEDUCTION: 'Abatimento / Quitacao em Folha Salarial',
  SETTLEMENT: 'Quitacao / Abatimento de Vale',
};

export function isAdvanceEntryCountingInBalance(entry: {
  status?: string | null;
  originMode?: string | null;
}): boolean {
  const st = String(entry.status || 'APPROVED').toUpperCase();
  if (st === 'APPROVED') return true;
  if (
    st === 'PENDING_STAFF_SIGNATURE' &&
    String(entry.originMode || '').toUpperCase() === 'ADMIN_REMOTE_SIGNATURE'
  ) {
    return true;
  }
  return false;
}

export const SELLER_ADVANCE_CATEGORIES = [
  'CLOSING_SHORTFALL',
  'PERSONAL_ADVANCE',
  'ROUTE_ADVANCE',
  'ADJUSTMENT_DIVERGENCE',
] as const;

export const PHOTOGRAPHER_ADVANCE_CATEGORIES = [
  'TRIP_EVENT_ADVANCE',
  'PERSONAL_ADVANCE',
  'ROUTE_EXPENSE',
  'ADJUSTMENT_DIVERGENCE',
] as const;

export function normalizeProfileRole(rawRole: unknown): AdvanceProfileRole {
  const up = String(rawRole || '').trim().toUpperCase();
  if (up === 'PHOTOGRAPHER' || up === 'FOTOGRAFO') return 'PHOTOGRAPHER';
  if (['SELLER', 'SELLER_MANAGER', 'VENDEDOR'].includes(up)) return 'SELLER';
  return 'STAFF';
}

export function rolesForProfile(profileRole: AdvanceProfileRole): string[] {
  if (profileRole === 'PHOTOGRAPHER') {
    return ['PHOTOGRAPHER', 'FOTOGRAFO'];
  }
  if (profileRole === 'STAFF') {
    return ['SUPERVISOR', 'OPERATOR', 'ADMIN', 'COMPANY_ADMIN'];
  }
  return ['SELLER', 'SELLER_MANAGER', 'VENDEDOR'];
}

export interface AdvanceEntryLike {
  id: string;
  direction: string;
  amountCents: number;
  status?: string | null;
  originMode?: string | null;
  createdAt: Date | string;
  dueDate?: Date | string | null;
}

export interface ComputedAdvanceSummary {
  totalDebitsCents: number;
  totalCreditsCents: number;
  totalOpenCents: number;
  pendingAdminApprovalCount: number;
  pendingAdminApprovalCents: number;
  pendingSignatureCount: number;
  oldestOpenDays: number;
  oldestOpenCreatedAt: string | null;
  hasPastDueDate: boolean;
  isOverLimit: boolean;
  isOverdue: boolean;
  hasAlert: boolean;
}

export function computeUserAdvanceSummary(
  entries: AdvanceEntryLike[],
  config: { advanceAlertLimitCents?: number | null; advanceAlertDays?: number | null },
  nowMs = Date.now()
): ComputedAdvanceSummary {
  const limitCents = config.advanceAlertLimitCents ?? 50000;
  const alertDays = config.advanceAlertDays ?? 7;

  const sorted = [...entries].sort((a, b) => {
    const tA = new Date(a.createdAt).getTime();
    const tB = new Date(b.createdAt).getTime();
    if (tA !== tB) return tA - tB;
    return String(a.id).localeCompare(String(b.id));
  });

  let totalDebitsCents = 0;
  let totalCreditsCents = 0;
  let pendingAdminApprovalCount = 0;
  let pendingAdminApprovalCents = 0;
  let pendingSignatureCount = 0;
  const debits: Array<{ amountCents: number; createdAt: Date; dueDate: Date | null }> = [];

  for (const e of sorted) {
    const amt = Math.max(0, Math.round(Number(e.amountCents || 0)));
    const st = String(e.status || 'APPROVED').toUpperCase();
    if (st === 'PENDING_ADMIN_APPROVAL') {
      pendingAdminApprovalCount += 1;
      pendingAdminApprovalCents += amt;
      continue;
    }
    if (st === 'PENDING_STAFF_SIGNATURE') {
      pendingSignatureCount += 1;
    }
    if (!isAdvanceEntryCountingInBalance(e)) {
      continue;
    }
    if (e.direction === 'CREDIT') {
      totalCreditsCents += amt;
    } else if (e.direction === 'DEBIT') {
      totalDebitsCents += amt;
      debits.push({
        amountCents: amt,
        createdAt: new Date(e.createdAt),
        dueDate: e.dueDate ? new Date(e.dueDate) : null,
      });
    }
  }

  const totalOpenCents = Math.max(0, totalDebitsCents - totalCreditsCents);

  // Consome créditos em ordem FIFO para identificar a idade e o vencimento do débito em aberto mais antigo
  let creditToApply = totalCreditsCents;
  let oldestOpenCreatedAt: Date | null = null;
  let hasPastDueDate = false;

  for (const d of debits) {
    if (creditToApply >= d.amountCents) {
      creditToApply -= d.amountCents;
      continue;
    }
    creditToApply = 0;
    if (!oldestOpenCreatedAt) {
      oldestOpenCreatedAt = d.createdAt;
    }
    if (d.dueDate && d.dueDate.getTime() < nowMs) {
      hasPastDueDate = true;
    }
  }

  const oldestOpenDays =
    totalOpenCents > 0 && oldestOpenCreatedAt
      ? Math.max(0, Math.floor((nowMs - oldestOpenCreatedAt.getTime()) / 86400000))
      : 0;

  const isOverLimit = totalOpenCents > limitCents;
  const isOverdue = totalOpenCents > 0 && (oldestOpenDays > alertDays || hasPastDueDate);

  return {
    totalDebitsCents,
    totalCreditsCents,
    totalOpenCents,
    pendingAdminApprovalCount,
    pendingAdminApprovalCents,
    pendingSignatureCount,
    oldestOpenDays,
    oldestOpenCreatedAt: oldestOpenCreatedAt ? oldestOpenCreatedAt.toISOString() : null,
    hasPastDueDate,
    isOverLimit,
    isOverdue,
    hasAlert: isOverLimit || isOverdue,
  };
}

export async function getCompanyAdvanceConfig(
  companyId: string,
  tx: Prisma.TransactionClient | typeof prisma = prisma
) {
  const company = await tx.company.findUnique({
    where: { id: companyId },
    select: {
      id: true,
      name: true,
      tradeName: true,
      companyPixKey: true,
      companyPixKeyType: true,
      advanceAlertLimitCents: true,
      advanceAlertDays: true,
    },
  });
  return {
    id: companyId,
    companyDisplayName: company?.tradeName?.trim() || company?.name?.trim() || 'Empresa',
    companyPixKey: company?.companyPixKey?.trim() || null,
    companyPixKeyType: company?.companyPixKeyType?.trim() || null,
    advanceAlertLimitCents: company?.advanceAlertLimitCents ?? 50000,
    advanceAlertDays: company?.advanceAlertDays ?? 7,
  };
}

export async function listAdvancesByCompanyRole(companyId: string, profileRole: AdvanceProfileRole) {
  const targetRoles = rolesForProfile(profileRole);

  const [companyConfig, users, entries] = await Promise.all([
    getCompanyAdvanceConfig(companyId),
    prisma.user.findMany({
      where: {
        companyId,
        active: true,
        role: { in: targetRoles },
      },
      select: {
        id: true,
        name: true,
        role: true,
        phone: true,
        pixKey: true,
      },
      orderBy: { name: 'asc' },
    }),
    prisma.staffAdvanceEntry.findMany({
      where: { companyId, profileRole },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    }),
  ]);

  const entriesByUser = new Map<string, typeof entries>();
  for (const e of entries) {
    const arr = entriesByUser.get(e.userId) || [];
    arr.push(e);
    entriesByUser.set(e.userId, arr);
  }

  // Inclui usuários que possuam movimentações nesse profileRole mesmo se inativos/alterados
  const knownUserIds = new Set(users.map((u) => u.id));
  const extraUserIds = Array.from(entriesByUser.keys()).filter((id) => !knownUserIds.has(id));
  const extraUsers =
    extraUserIds.length > 0
      ? await prisma.user.findMany({
          where: { id: { in: extraUserIds }, companyId },
          select: { id: true, name: true, role: true, phone: true, pixKey: true },
        })
      : [];

  const allUsers = [...users, ...extraUsers];

  let totalOpenCents = 0;
  let usersWithBalanceCount = 0;
  let usersOverAlertCount = 0;

  const items = allUsers
    .map((u) => {
      const userEntries = entriesByUser.get(u.id) || [];
      const summary = computeUserAdvanceSummary(userEntries, companyConfig);
      if (summary.totalOpenCents > 0) usersWithBalanceCount += 1;
      if (summary.hasAlert) usersOverAlertCount += 1;
      totalOpenCents += summary.totalOpenCents;
      const latestEntry = userEntries.length > 0 ? userEntries[userEntries.length - 1] : null;
      return {
        userId: u.id,
        name: u.name,
        role: u.role,
        profileRole,
        phone: u.phone || null,
        pixKey: u.pixKey || null,
        entriesCount: userEntries.length,
        lastMovementAt: latestEntry ? latestEntry.createdAt : null,
        ...summary,
      };
    })
    .sort((a, b) => {
      if (b.totalOpenCents !== a.totalOpenCents) return b.totalOpenCents - a.totalOpenCents;
      if (a.hasAlert !== b.hasAlert) return a.hasAlert ? -1 : 1;
      return a.name.localeCompare(b.name);
    });

  return {
    profileRole,
    companyConfig,
    summary: {
      totalOpenCents,
      usersCount: items.length,
      usersWithBalanceCount,
      usersOverAlertCount,
    },
    professionals: items,
  };
}

export async function getUserAdvanceStatement(companyId: string, userId: string) {
  const user = await prisma.user.findFirst({
    where: { id: userId, companyId },
    select: {
      id: true,
      name: true,
      role: true,
      phone: true,
      pixKey: true,
      active: true,
    },
  });

  if (!user) {
    return null;
  }

  const profileRole = normalizeProfileRole(user.role);
  const [companyConfig, entries] = await Promise.all([
    getCompanyAdvanceConfig(companyId),
    prisma.staffAdvanceEntry.findMany({
      where: { companyId, userId },
      include: {
        batch: { select: { id: true, name: true, city: true } },
        createdBy: { select: { id: true, name: true } },
      },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    }),
  ]);

  const summary = computeUserAdvanceSummary(entries, companyConfig);

  return {
    user: {
      ...user,
      profileRole,
    },
    companyConfig,
    summary,
    entries: [...entries].reverse(),
  };
}

export async function createDebitAdvance(params: {
  companyId: string;
  userId: string;
  profileRole: AdvanceProfileRole;
  category: string;
  amountCents: number;
  status?: 'APPROVED' | 'PENDING_ADMIN_APPROVAL' | 'PENDING_STAFF_SIGNATURE';
  originMode?: 'ADMIN_IN_PERSON' | 'ADMIN_REMOTE_SIGNATURE' | 'STAFF_REQUEST' | 'CASH_REPASSE_CONVERSION';
  dueDate?: Date | null;
  notes?: string | null;
  receiptUrl?: string | null;
  signatureBase64?: string | null;
  signedAt?: Date | null;
  signedByUserId?: string | null;
  signedIp?: string | null;
  approvedByUserId?: string | null;
  approvedAt?: Date | null;
  monthlyStaffClosingId?: string | null;
  batchId?: string | null;
  closingReference?: string | null;
  createdById?: string | null;
  createdByName?: string | null;
  generatePdf?: boolean;
  tx?: Prisma.TransactionClient;
}) {
  const run = async (tx: Prisma.TransactionClient) => {
    const cleanRef = params.closingReference?.trim() || null;
    if (cleanRef) {
      const existing = await tx.staffAdvanceEntry.findFirst({
        where: {
          companyId: params.companyId,
          closingReference: cleanRef,
          direction: 'DEBIT',
        },
      });
      if (existing) {
        return { entry: existing, alreadyExisted: true };
      }
    }

    const cleanSig = params.signatureBase64?.trim() || null;
    const effectiveStatus = params.status || 'APPROVED';
    const effectiveOrigin = params.originMode || 'ADMIN_IN_PERSON';
    const now = new Date();

    let entry = await tx.staffAdvanceEntry.create({
      data: {
        companyId: params.companyId,
        userId: params.userId,
        profileRole: params.profileRole,
        category: params.category,
        direction: 'DEBIT',
        amountCents: params.amountCents,
        status: effectiveStatus,
        originMode: effectiveOrigin,
        dueDate: params.dueDate ?? null,
        notes: params.notes?.trim() || null,
        receiptUrl: params.receiptUrl?.trim() || null,
        signatureBase64: cleanSig,
        signedAt: params.signedAt ?? (cleanSig ? now : null),
        signedByUserId: params.signedByUserId ?? (cleanSig ? params.userId : null),
        signedIp: params.signedIp || null,
        approvedByUserId:
          params.approvedByUserId ?? (effectiveStatus === 'APPROVED' ? params.createdById || null : null),
        approvedAt: params.approvedAt ?? (effectiveStatus === 'APPROVED' ? now : null),
        monthlyStaffClosingId: params.monthlyStaffClosingId || null,
        batchId: params.batchId || null,
        closingReference: cleanRef,
        createdById: params.createdById || null,
      },
      include: {
        batch: { select: { id: true, name: true, city: true } },
        createdBy: { select: { id: true, name: true } },
      },
    });

    if (params.generatePdf !== false && effectiveStatus === 'APPROVED' && cleanSig) {
      const [companyRow, targetUser] = await Promise.all([
        tx.company.findUnique({
          where: { id: params.companyId },
          select: { name: true, tradeName: true, cnpj: true },
        }),
        tx.user.findUnique({
          where: { id: params.userId },
          select: { name: true, cpf: true, role: true },
        }),
      ]);
      const sigHash = crypto.createHash('sha256').update(cleanSig).digest('hex').toUpperCase();
      const pdfDoc = await archiveFinancialPdf({
        companyId: params.companyId,
        userId: params.userId,
        documentType: 'ADVANCE_RECEIPT',
        referenceId: entry.id,
        title: `Recibo de Vale - ${targetUser?.name || 'Funcionario'} (${formatBrlFromCents(params.amountCents)})`,
        employeeName: targetUser?.name || 'Funcionario',
        referenceDate: entry.createdAt,
        amountCents: params.amountCents,
        createdById: params.createdById || null,
        spec: {
          companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
          companyCnpj: companyRow?.cnpj || null,
          documentTitle: 'RECIBO DE VALE / ADIANTAMENTO DE FUNCIONARIO',
          documentSubtitle: ADVANCE_CATEGORY_LABELS_PT[params.category] || params.category,
          protocolCode: `VALE-${entry.id.slice(0, 8).toUpperCase()}`,
          issuedAt: entry.createdAt,
          sections: [
            {
              heading: 'Identificacao do Funcionario',
              rows: [
                { label: 'Nome', value: targetUser?.name || 'Funcionario' },
                { label: 'CPF', value: targetUser?.cpf || 'Nao informado' },
                { label: 'Perfil / Cargo', value: targetUser?.role || params.profileRole },
              ],
            },
            {
              heading: 'Detalhes do Lancamento',
              rows: [
                { label: 'Natureza', value: ADVANCE_CATEGORY_LABELS_PT[params.category] || params.category },
                { label: 'Valor', value: formatBrlFromCents(params.amountCents) },
                { label: 'Origem', value: effectiveOrigin },
                { label: 'Observacoes', value: params.notes?.trim() || 'Sem observacoes adicionais' },
                { label: 'Lancado por', value: params.createdByName || 'Administracao' },
              ],
            },
          ],
          legalClause:
            'Declaro ter recebido / retido a importancia acima especificada e autorizo expressamente o desconto integral deste valor no meu fechamento de comissoes e/ou folha salarial, conforme politica interna da empresa.',
          signatureInfo: {
            signed: true,
            signerName: targetUser?.name || 'Funcionario',
            signedAt: entry.signedAt || now,
            signedIp: entry.signedIp || null,
            signatureHash: sigHash,
          },
        },
        metadata: {
          advanceId: entry.id,
          category: params.category,
          originMode: effectiveOrigin,
        },
        tx,
      });

      entry = await tx.staffAdvanceEntry.update({
        where: { id: entry.id },
        data: { pdfDocumentId: pdfDoc.id },
        include: {
          batch: { select: { id: true, name: true, city: true } },
          createdBy: { select: { id: true, name: true } },
        },
      });
    }

    await recordOperationalAuditEvent(
      {
        companyId: params.companyId,
        category: 'PAYMENT',
        action: 'ADVANCE_DEBIT_CREATED',
        entityType: 'StaffAdvanceEntry',
        entityReference: `ADV-${entry.id.slice(0, 8)}`,
        entityId: entry.id,
        authorUserId: params.createdById || null,
        authorName: params.createdByName || 'Administrador',
        newValues: {
          targetUserId: params.userId,
          profileRole: params.profileRole,
          category: params.category,
          amountCents: params.amountCents,
          batchId: params.batchId || null,
          closingReference: cleanRef,
        },
        reason: params.notes?.trim() || null,
      },
      tx
    );

    return { entry, alreadyExisted: false };
  };

  if (params.tx) {
    return await run(params.tx);
  }
  return await prisma.$transaction(run);
}

export async function settleAdvance(params: {
  companyId: string;
  userId: string;
  amountCents: number;
  category?: string;
  notes?: string | null;
  receiptUrl?: string | null;
  batchId?: string | null;
  closingReference?: string | null;
  createdById?: string | null;
  createdByName?: string | null;
  tx?: Prisma.TransactionClient;
}) {
  const run = async (tx: Prisma.TransactionClient) => {
    const cleanRef = params.closingReference?.trim() || null;
    if (cleanRef) {
      const existing = await tx.staffAdvanceEntry.findFirst({
        where: {
          companyId: params.companyId,
          closingReference: cleanRef,
          direction: 'CREDIT',
        },
      });
      if (existing) {
        return { entry: existing, alreadyExisted: true, remainingOpenCents: null as number | null };
      }
    }

    const user = await tx.user.findFirst({
      where: { id: params.userId, companyId: params.companyId },
      select: { id: true, role: true, name: true },
    });
    if (!user) {
      throw { status: 404, message: 'Profissional não encontrado nesta empresa.' };
    }

    const existingEntries = await tx.staffAdvanceEntry.findMany({
      where: { companyId: params.companyId, userId: params.userId },
      select: { direction: true, amountCents: true, status: true, originMode: true },
    });

    let openCents = 0;
    for (const e of existingEntries) {
      if (!isAdvanceEntryCountingInBalance(e)) continue;
      if (e.direction === 'DEBIT') openCents += e.amountCents;
      else if (e.direction === 'CREDIT') openCents -= e.amountCents;
    }
    openCents = Math.max(0, openCents);

    if (openCents <= 0) {
      throw { status: 409, message: 'Profissional não possui saldo de vale em aberto para abater.' };
    }
    if (params.amountCents <= 0) {
      throw { status: 400, message: 'O valor do abatimento deve ser maior que zero.' };
    }
    if (params.amountCents > openCents) {
      throw {
        status: 400,
        message: `Valor de abatimento (${(params.amountCents / 100).toFixed(2)}) excede o saldo em aberto (${(openCents / 100).toFixed(2)}).`,
      };
    }

    const profileRole = normalizeProfileRole(user.role);
    let entry = await tx.staffAdvanceEntry.create({
      data: {
        companyId: params.companyId,
        userId: params.userId,
        profileRole,
        category: params.category || 'SETTLEMENT',
        direction: 'CREDIT',
        amountCents: params.amountCents,
        status: 'APPROVED',
        notes: params.notes?.trim() || null,
        receiptUrl: params.receiptUrl?.trim() || null,
        batchId: params.batchId || null,
        closingReference: cleanRef,
        createdById: params.createdById || null,
        approvedByUserId: params.createdById || null,
        approvedAt: new Date(),
      },
      include: {
        batch: { select: { id: true, name: true, city: true } },
        createdBy: { select: { id: true, name: true } },
      },
    });

    if (!cleanRef || !cleanRef.startsWith('monthly_staff_closing_')) {
      const companyRow = await tx.company.findUnique({
        where: { id: params.companyId },
        select: { name: true, tradeName: true, cnpj: true },
      });
      const remainingAfter = Math.max(0, openCents - params.amountCents);
      const pdfDoc = await archiveFinancialPdf({
        companyId: params.companyId,
        userId: params.userId,
        documentType: 'DEBT_SETTLEMENT',
        referenceId: entry.id,
        title: `Quitacao / Abatimento de Debito - ${user.name} (${formatBrlFromCents(params.amountCents)})`,
        employeeName: user.name,
        referenceDate: entry.createdAt,
        amountCents: params.amountCents,
        createdById: params.createdById || null,
        spec: {
          companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
          companyCnpj: companyRow?.cnpj || null,
          documentTitle: 'COMPROVANTE DE ABATIMENTO / QUITACAO DE SALDO DEVEDOR',
          documentSubtitle: ADVANCE_CATEGORY_LABELS_PT[entry.category] || 'Quitacao de Vale',
          protocolCode: `QUIT-${entry.id.slice(0, 8).toUpperCase()}`,
          issuedAt: entry.createdAt,
          sections: [
            {
              heading: 'Funcionario',
              rows: [
                { label: 'Nome', value: user.name },
                { label: 'Perfil', value: user.role },
              ],
            },
            {
              heading: 'Resumo Financeiro da Baixa',
              rows: [
                { label: 'Saldo Devedor Anterior', value: formatBrlFromCents(openCents) },
                { label: 'Valor Abatido / Quitado', value: formatBrlFromCents(params.amountCents) },
                { label: 'Saldo Restante em Aberto', value: formatBrlFromCents(remainingAfter) },
                { label: 'Responsavel', value: params.createdByName || 'Administracao' },
                { label: 'Observacoes', value: params.notes?.trim() || 'Baixa administrativa de debito' },
              ],
            },
          ],
        },
        metadata: {
          advanceEntryId: entry.id,
          previousOpenCents: openCents,
          remainingOpenCents: remainingAfter,
        },
        tx,
      });

      entry = await tx.staffAdvanceEntry.update({
        where: { id: entry.id },
        data: { pdfDocumentId: pdfDoc.id },
        include: {
          batch: { select: { id: true, name: true, city: true } },
          createdBy: { select: { id: true, name: true } },
        },
      });
    }

    await recordOperationalAuditEvent(
      {
        companyId: params.companyId,
        category: 'PAYMENT',
        action: 'ADVANCE_CREDIT_SETTLED',
        entityType: 'StaffAdvanceEntry',
        entityReference: `ADV-${entry.id.slice(0, 8)}`,
        entityId: entry.id,
        authorUserId: params.createdById || null,
        authorName: params.createdByName || 'Administrador',
        previousValues: { openCents },
        newValues: {
          targetUserId: params.userId,
          profileRole,
          category: entry.category,
          amountCents: params.amountCents,
          remainingOpenCents: Math.max(0, openCents - params.amountCents),
          closingReference: cleanRef,
        },
        reason: params.notes?.trim() || null,
      },
      tx
    );

    return {
      entry,
      alreadyExisted: false,
      remainingOpenCents: Math.max(0, openCents - params.amountCents),
    };
  };

  if (params.tx) {
    return await run(params.tx);
  }
  return await prisma.$transaction(run, {
    isolationLevel: Prisma.TransactionIsolationLevel.Serializable,
  });
}

export async function getOpenAdvancesStatsSummary(companyId: string) {
  const entries = await prisma.staffAdvanceEntry.findMany({
    where: { companyId },
    select: {
      userId: true,
      profileRole: true,
      direction: true,
      amountCents: true,
      status: true,
      originMode: true,
    },
  });

  const userBalances = new Map<string, { profileRole: AdvanceProfileRole; openCents: number }>();
  for (const e of entries) {
    if (!isAdvanceEntryCountingInBalance(e)) continue;
    const role = normalizeProfileRole(e.profileRole);
    const cur = userBalances.get(e.userId) || { profileRole: role, openCents: 0 };
    cur.openCents += e.direction === 'DEBIT' ? e.amountCents : -e.amountCents;
    userBalances.set(e.userId, cur);
  }

  let totalVendedoresCents = 0;
  let totalFotografosCents = 0;
  let qtdVendedoresComSaldo = 0;
  let qtdFotografosComSaldo = 0;

  for (const bal of userBalances.values()) {
    const open = Math.max(0, bal.openCents);
    if (open <= 0) continue;
    if (bal.profileRole === 'PHOTOGRAPHER') {
      totalFotografosCents += open;
      qtdFotografosComSaldo += 1;
    } else {
      totalVendedoresCents += open;
      qtdVendedoresComSaldo += 1;
    }
  }

  return {
    totalVendedoresCents,
    totalFotografosCents,
    totalGeralCents: totalVendedoresCents + totalFotografosCents,
    qtdVendedoresComSaldo,
    qtdFotografosComSaldo,
  };
}

/**
 * Etapa 69 — Visão Unificada "Vale Funcionário" (Vendedores, Fotógrafos, Supervisores e Equipe).
 */
export async function listAllCompanyStaffAdvances(companyId: string, roleFilter = 'ALL') {
  const [companyConfig, users, entries] = await Promise.all([
    getCompanyAdvanceConfig(companyId),
    prisma.user.findMany({
      where: {
        companyId,
        active: true,
        role: { notIn: ['SUPER_ADMIN'] },
      },
      select: {
        id: true,
        name: true,
        cpf: true,
        role: true,
        phone: true,
        pixKey: true,
        baseSalaryCents: true,
      },
      orderBy: { name: 'asc' },
    }),
    prisma.staffAdvanceEntry.findMany({
      where: { companyId },
      include: {
        user: { select: { id: true, name: true, role: true } },
        createdBy: { select: { id: true, name: true } },
      },
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
    }),
  ]);

  const normFilter = String(roleFilter || 'ALL').trim().toUpperCase();
  const filteredUsers =
    normFilter === 'ALL'
      ? users
      : users.filter((u) => {
          const pr = normalizeProfileRole(u.role);
          if (normFilter === 'SELLER') return pr === 'SELLER';
          if (normFilter === 'PHOTOGRAPHER') return pr === 'PHOTOGRAPHER';
          if (normFilter === 'STAFF' || normFilter === 'SUPERVISOR') return pr === 'STAFF';
          return String(u.role).toUpperCase() === normFilter;
        });

  const entriesByUser = new Map<string, typeof entries>();
  const pendingAdminApprovals: typeof entries = [];
  const pendingSignatures: typeof entries = [];

  for (const e of entries) {
    const arr = entriesByUser.get(e.userId) || [];
    arr.push(e);
    entriesByUser.set(e.userId, arr);
    if (e.status === 'PENDING_ADMIN_APPROVAL') pendingAdminApprovals.push(e);
    if (e.status === 'PENDING_STAFF_SIGNATURE') pendingSignatures.push(e);
  }

  let totalOpenCents = 0;
  let usersWithBalanceCount = 0;
  let usersOverAlertCount = 0;

  const staff = filteredUsers
    .map((u) => {
      const userEntries = entriesByUser.get(u.id) || [];
      const summary = computeUserAdvanceSummary(userEntries, companyConfig);
      if (summary.totalOpenCents > 0) usersWithBalanceCount += 1;
      if (summary.hasAlert) usersOverAlertCount += 1;
      totalOpenCents += summary.totalOpenCents;
      const latestEntry = userEntries.length > 0 ? userEntries[userEntries.length - 1] : null;
      return {
        userId: u.id,
        name: u.name,
        cpf: u.cpf || null,
        role: u.role,
        profileRole: normalizeProfileRole(u.role),
        phone: u.phone || null,
        pixKey: u.pixKey || null,
        entriesCount: userEntries.length,
        lastMovementAt: latestEntry ? latestEntry.createdAt : null,
        ...summary,
      };
    })
    .sort((a, b) => {
      if (b.pendingAdminApprovalCount !== a.pendingAdminApprovalCount) {
        return b.pendingAdminApprovalCount - a.pendingAdminApprovalCount;
      }
      if (b.totalOpenCents !== a.totalOpenCents) return b.totalOpenCents - a.totalOpenCents;
      return a.name.localeCompare(b.name);
    });

  return {
    roleFilter: normFilter,
    companyConfig,
    summary: {
      totalOpenCents,
      usersCount: staff.length,
      usersWithBalanceCount,
      usersOverAlertCount,
      pendingAdminApprovalsCount: pendingAdminApprovals.length,
      pendingSignaturesCount: pendingSignatures.length,
    },
    pendingAdminApprovals: [...pendingAdminApprovals].reverse(),
    pendingSignatures: [...pendingSignatures].reverse(),
    staff,
  };
}

export async function approveOrRejectStaffAdvanceRequest(params: {
  companyId: string;
  advanceId: string;
  decision: 'APPROVED' | 'REJECTED';
  rejectionReason?: string | null;
  adminUserId: string;
  adminName: string;
  ipAddress?: string | null;
}) {
  return await prisma.$transaction(async (tx) => {
    const existing = await tx.staffAdvanceEntry.findFirst({
      where: { id: params.advanceId, companyId: params.companyId },
    });
    if (!existing) {
      throw Object.assign(new Error('Solicitação de vale não encontrada.'), { status: 404 });
    }
    if (existing.status !== 'PENDING_ADMIN_APPROVAL') {
      throw Object.assign(new Error(`Este vale já está no status ${existing.status}.`), { status: 409 });
    }

    const now = new Date();
    if (params.decision === 'REJECTED') {
      const updated = await tx.staffAdvanceEntry.update({
        where: { id: existing.id },
        data: {
          status: 'REJECTED',
          approvedByUserId: params.adminUserId,
          approvedAt: now,
          rejectionReason: params.rejectionReason?.trim() || 'Recusado pela administração',
        },
      });
      await recordOperationalAuditEvent(
        {
          companyId: params.companyId,
          category: 'PAYMENT',
          action: 'ADVANCE_REQUEST_REJECTED',
          entityType: 'StaffAdvanceEntry',
          entityReference: `ADV-${updated.id.slice(0, 8)}`,
          entityId: updated.id,
          newValues: { status: 'REJECTED', reason: updated.rejectionReason },
          authorUserId: params.adminUserId,
          authorName: params.adminName,
          authorRole: 'ADMIN',
          ipAddress: params.ipAddress || null,
        },
        tx
      );
      return updated;
    }

    let pdfDocId: string | null = existing.pdfDocumentId || null;
    if (!pdfDocId) {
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
      const sigHash = existing.signatureBase64
        ? crypto.createHash('sha256').update(existing.signatureBase64).digest('hex').toUpperCase()
        : null;
      const pdfDoc = await archiveFinancialPdf({
        companyId: params.companyId,
        userId: existing.userId,
        documentType: 'ADVANCE_RECEIPT',
        referenceId: existing.id,
        title: `Recibo de Vale Aprovado - ${targetUser?.name || 'Funcionario'} (${formatBrlFromCents(existing.amountCents)})`,
        employeeName: targetUser?.name || 'Funcionario',
        referenceDate: existing.createdAt,
        amountCents: existing.amountCents,
        createdById: params.adminUserId,
        spec: {
          companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
          companyCnpj: companyRow?.cnpj || null,
          documentTitle: 'RECIBO DE VALE / ADIANTAMENTO DE FUNCIONARIO',
          documentSubtitle: `${ADVANCE_CATEGORY_LABELS_PT[existing.category] || existing.category} • Aprovado pelo Admin`,
          protocolCode: `VALE-${existing.id.slice(0, 8).toUpperCase()}`,
          issuedAt: now,
          sections: [
            {
              heading: 'Funcionario',
              rows: [
                { label: 'Nome', value: targetUser?.name || 'Funcionario' },
                { label: 'CPF', value: targetUser?.cpf || 'Nao informado' },
                { label: 'Cargo', value: targetUser?.role || existing.profileRole },
              ],
            },
            {
              heading: 'Detalhes do Vale Aprovado',
              rows: [
                { label: 'Categoria', value: ADVANCE_CATEGORY_LABELS_PT[existing.category] || existing.category },
                { label: 'Valor', value: formatBrlFromCents(existing.amountCents) },
                { label: 'Motivo / Observacao', value: existing.notes || 'Sem observacao' },
                { label: 'Liberado por', value: params.adminName },
              ],
            },
          ],
          legalClause:
            'Declaro ter recebido / retido a importancia acima especificada e autorizo expressamente o desconto integral deste valor no fechamento mensal de comissoes e/ou folha salarial.',
          signatureInfo: {
            signed: Boolean(existing.signatureBase64),
            signerName: targetUser?.name || 'Funcionario',
            signedAt: existing.signedAt || existing.createdAt,
            signedIp: existing.signedIp || null,
            signatureHash: sigHash,
          },
        },
        metadata: {
          advanceId: existing.id,
          approvedBy: params.adminName,
        },
        tx,
      });
      pdfDocId = pdfDoc.id;
    }

    const updated = await tx.staffAdvanceEntry.update({
      where: { id: existing.id },
      data: {
        status: 'APPROVED',
        approvedByUserId: params.adminUserId,
        approvedAt: now,
        pdfDocumentId: pdfDocId,
      },
    });

    await recordOperationalAuditEvent(
      {
        companyId: params.companyId,
        category: 'PAYMENT',
        action: 'ADVANCE_REQUEST_APPROVED',
        entityType: 'StaffAdvanceEntry',
        entityReference: `ADV-${updated.id.slice(0, 8)}`,
        entityId: updated.id,
        newValues: { status: 'APPROVED', amountCents: updated.amountCents, pdfDocumentId: pdfDocId },
        authorUserId: params.adminUserId,
        authorName: params.adminName,
        authorRole: 'ADMIN',
        ipAddress: params.ipAddress || null,
      },
      tx
    );

    return updated;
  });
}

export async function signRemoteStaffAdvance(params: {
  companyId: string;
  advanceId: string;
  signerUserId: string;
  signatureBase64: string;
  signedIp?: string | null;
}) {
  const cleanSig = String(params.signatureBase64 || '').trim();
  if (cleanSig.length < 20) {
    throw Object.assign(new Error('Assinatura digital válida em tela cheia é obrigatória.'), { status: 400 });
  }

  return await prisma.$transaction(async (tx) => {
    const existing = await tx.staffAdvanceEntry.findFirst({
      where: { id: params.advanceId, companyId: params.companyId },
    });
    if (!existing) {
      throw Object.assign(new Error('Vale não encontrado.'), { status: 404 });
    }
    if (existing.userId !== params.signerUserId) {
      throw Object.assign(new Error('Você só pode assinar vales vinculados à sua própria conta.'), { status: 403 });
    }
    if (existing.status === 'REJECTED' || existing.status === 'CANCELLED') {
      throw Object.assign(new Error(`Este vale está ${existing.status} e não pode ser assinado.`), { status: 409 });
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
    const pdfDoc = await archiveFinancialPdf({
      companyId: params.companyId,
      userId: existing.userId,
      documentType: 'ADVANCE_RECEIPT',
      referenceId: existing.id,
      title: `Recibo de Vale Assinado - ${targetUser?.name || 'Funcionario'} (${formatBrlFromCents(existing.amountCents)})`,
      employeeName: targetUser?.name || 'Funcionario',
      referenceDate: existing.createdAt,
      amountCents: existing.amountCents,
      createdById: params.signerUserId,
      spec: {
        companyName: companyRow?.tradeName || companyRow?.name || 'Empresa',
        companyCnpj: companyRow?.cnpj || null,
        documentTitle: 'RECIBO DE VALE / ADIANTAMENTO DE FUNCIONARIO',
        documentSubtitle: `${ADVANCE_CATEGORY_LABELS_PT[existing.category] || existing.category} • Assinado Remotamente`,
        protocolCode: `VALE-${existing.id.slice(0, 8).toUpperCase()}`,
        issuedAt: now,
        sections: [
          {
            heading: 'Funcionario',
            rows: [
              { label: 'Nome', value: targetUser?.name || 'Funcionario' },
              { label: 'CPF', value: targetUser?.cpf || 'Nao informado' },
              { label: 'Cargo', value: targetUser?.role || existing.profileRole },
            ],
          },
          {
            heading: 'Detalhes do Lancamento',
            rows: [
              { label: 'Categoria', value: ADVANCE_CATEGORY_LABELS_PT[existing.category] || existing.category },
              { label: 'Valor', value: formatBrlFromCents(existing.amountCents) },
              { label: 'Observacoes', value: existing.notes || 'Sem observacao' },
            ],
          },
        ],
        legalClause:
          'Declaro ter recebido / retido a importancia acima especificada e autorizo expressamente o desconto integral deste valor no fechamento mensal de comissoes e/ou folha salarial.',
        signatureInfo: {
          signed: true,
          signerName: targetUser?.name || 'Funcionario',
          signedAt: now,
          signedIp: params.signedIp || null,
          signatureHash: sigHash,
        },
      },
      metadata: {
        advanceId: existing.id,
        signedRemotely: true,
      },
      tx,
    });

    const updated = await tx.staffAdvanceEntry.update({
      where: { id: existing.id },
      data: {
        status: 'APPROVED',
        signatureBase64: cleanSig,
        signedAt: now,
        signedByUserId: params.signerUserId,
        signedIp: params.signedIp || null,
        pdfDocumentId: pdfDoc.id,
      },
    });

    return updated;
  });
}
