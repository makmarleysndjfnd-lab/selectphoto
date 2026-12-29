import crypto from 'crypto';
import { Prisma } from '@prisma/client';
import { prisma } from './prisma';
import { recordOperationalAuditEvent } from './operationalAuditService';

const SAO_PAULO_OFFSET_MS = -3 * 60 * 60 * 1000;

function getBrtYmd(date: Date = new Date()): string {
  const br = new Date(date.getTime() + SAO_PAULO_OFFSET_MS);
  const y = br.getUTCFullYear();
  const m = String(br.getUTCMonth() + 1).padStart(2, '0');
  const d = String(br.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function getPinSecret(): string {
  return process.env.JWT_SECRET || 'lumora-dev-price-override-secret';
}

function normalizeFichaRef(raw: string): string {
  return String(raw || '').trim().toUpperCase();
}

/**
 * Gera um PIN determinístico de 6 dígitos (HMAC-SHA256) vinculado à empresa,
 * referência da ficha (visibleCode/sequenceNumber/clientId), quantidade de books,
 * valor autorizado em centavos e data BRT.
 */
export function computeOfflinePriceOverridePin(params: {
  companyId: string;
  fichaRef: string;
  bookQuantity: number;
  authorizedValueCents: number;
  dayBucketBrt?: string;
}): string {
  const bucket = params.dayBucketBrt || getBrtYmd();
  const qty = Math.max(1, Math.round(Number(params.bookQuantity || 1)));
  const cents = Math.max(1, Math.round(Number(params.authorizedValueCents || 0)));
  const payload = `lumora:price-override:v1:${params.companyId}:${normalizeFichaRef(
    params.fichaRef
  )}:${qty}:${cents}:${bucket}`;
  const digest = crypto.createHmac('sha256', getPinSecret()).update(payload).digest();
  const num = digest.readUInt32BE(0) % 1_000_000;
  return String(num).padStart(6, '0');
}

export function hashPinForAudit(pin: string): string {
  return crypto
    .createHash('sha256')
    .update(`lumora-pin:${String(pin).replace(/\D/g, '')}`)
    .digest('hex');
}

export function verifyOfflinePriceOverridePin(params: {
  pin: string;
  companyId: string;
  fichaRefs: Array<string | null | undefined>;
  bookQuantity: number;
  saleValueCents: number;
  referenceDate?: Date;
}): { valid: boolean; matchedRef?: string; matchedDay?: string } {
  const cleanPin = String(params.pin || '').replace(/\D/g, '');
  if (cleanPin.length !== 6) return { valid: false };

  const now = params.referenceDate || new Date();
  const yesterday = new Date(now.getTime() - 24 * 60 * 60 * 1000);
  const buckets = [getBrtYmd(now), getBrtYmd(yesterday)];
  const refs = Array.from(
    new Set(
      params.fichaRefs
        .map((r) => (r ? normalizeFichaRef(r) : ''))
        .filter((r) => r.length > 0)
    )
  );

  for (const ref of refs) {
    for (const dayBucketBrt of buckets) {
      const expected = computeOfflinePriceOverridePin({
        companyId: params.companyId,
        fichaRef: ref,
        bookQuantity: params.bookQuantity,
        authorizedValueCents: params.saleValueCents,
        dayBucketBrt,
      });
      const bufA = Buffer.from(cleanPin, 'utf8');
      const bufB = Buffer.from(expected, 'utf8');
      if (bufA.length === bufB.length && crypto.timingSafeEqual(bufA, bufB)) {
        return { valid: true, matchedRef: ref, matchedDay: dayBucketBrt };
      }
    }
  }
  return { valid: false };
}

export async function generateAdminOfflinePin(params: {
  companyId: string;
  fichaCodeOrClientId: string;
  bookQuantity: number;
  authorizedValueCents: number;
  reason: string;
  adminUserId: string;
  adminName: string;
  ipAddress?: string | null;
}) {
  const rawRef = String(params.fichaCodeOrClientId || '').trim();
  if (!rawRef) {
    throw Object.assign(new Error('Informe o código ou ID da ficha.'), { status: 400 });
  }
  const qty = Math.max(1, Math.round(Number(params.bookQuantity || 1)));
  const cents = Math.round(Number(params.authorizedValueCents || 0));
  if (!Number.isFinite(cents) || cents <= 0) {
    throw Object.assign(new Error('Valor autorizado deve ser maior que zero.'), { status: 400 });
  }
  const reason = String(params.reason || '').trim();
  if (reason.length < 3) {
    throw Object.assign(new Error('Informe o motivo da liberação (mín. 3 caracteres).'), {
      status: 400,
    });
  }

  const client = await prisma.client.findFirst({
    where: {
      companyId: params.companyId,
      OR: [
        { id: rawRef },
        { visibleCode: { equals: rawRef, mode: 'insensitive' } },
        { sequenceNumber: { equals: rawRef, mode: 'insensitive' } },
      ],
    },
    select: {
      id: true,
      name: true,
      visibleCode: true,
      sequenceNumber: true,
      assignedSellerId: true,
    },
  });

  const canonicalRef = client?.visibleCode || client?.sequenceNumber || rawRef;
  const dayBucketBrt = getBrtYmd();
  const pin = computeOfflinePriceOverridePin({
    companyId: params.companyId,
    fichaRef: canonicalRef,
    bookQuantity: qty,
    authorizedValueCents: cents,
    dayBucketBrt,
  });

  const expiresAt = new Date(Date.now() + 36 * 60 * 60 * 1000);
  const requestRecord = await prisma.salePriceOverrideRequest.create({
    data: {
      companyId: params.companyId,
      clientId: client?.id || canonicalRef,
      sellerId: client?.assignedSellerId || params.adminUserId,
      bookQuantity: qty,
      requestedValueCents: cents,
      minimumRequiredCents: cents,
      reason,
      status: 'APPROVED',
      approvedByUserId: params.adminUserId,
      approvedByName: params.adminName,
      approvedAt: new Date(),
      pinCodeHash: hashPinForAudit(pin),
      expiresAt,
    },
  });

  await recordOperationalAuditEvent({
    companyId: params.companyId,
    category: 'DISCOUNT',
    action: 'SALE_PRICE_OVERRIDE_PIN_GENERATED',
    entityType: 'CLIENT',
    entityReference: canonicalRef,
    entityId: client?.id || null,
    newValues: {
      fichaRef: canonicalRef,
      bookQuantity: qty,
      authorizedValueCents: cents,
      pinHash: hashPinForAudit(pin),
      dayBucketBrt,
    },
    reason,
    authorUserId: params.adminUserId,
    authorName: params.adminName,
    authorRole: 'ADMIN',
    ipAddress: params.ipAddress || null,
  });

  return {
    pin,
    formattedPin: `${pin.slice(0, 3)}-${pin.slice(3)}`,
    fichaRef: canonicalRef,
    clientId: client?.id || null,
    clientName: client?.name || null,
    bookQuantity: qty,
    authorizedValueCents: cents,
    validForDateBrt: dayBucketBrt,
    expiresAt: expiresAt.toISOString(),
    overrideRequestId: requestRecord?.id || null,
  };
}

export async function resolveSalePriceOverrideApproval(params: {
  tx: Prisma.TransactionClient;
  companyId: string;
  client: { id: string; visibleCode?: string | null; sequenceNumber?: string | null };
  sellerId: string;
  callerRole?: string | null;
  callerUserId?: string | null;
  bookQuantity: number;
  saleValueCents: number;
  priceOverrideRequestId?: string | null;
  priceOverridePin?: string | null;
  priceOverrideReason?: string | null;
}): Promise<{
  approved: boolean;
  approvedById: string | null;
  reason: string | null;
  pinUsed: boolean;
  consumedRequestId: string | null;
}> {
  const managerRoles = ['COMPANY_ADMIN', 'ADMIN', 'SUPERVISOR', 'SUPER_ADMIN'];
  if (managerRoles.includes(String(params.callerRole || '').toUpperCase())) {
    return {
      approved: true,
      approvedById: params.callerUserId || params.sellerId,
      reason: params.priceOverrideReason?.trim() || 'Liberação direta pelo Administrador',
      pinUsed: false,
      consumedRequestId: null,
    };
  }

  // 1. Verificar aprovação online explícita ou pendente já aprovada para esta ficha/vendedor
  const approvedRequest = await params.tx.salePriceOverrideRequest.findFirst({
    where: {
      companyId: params.companyId,
      clientId: params.client.id,
      sellerId: params.sellerId,
      status: 'APPROVED',
      ...(params.priceOverrideRequestId ? { id: params.priceOverrideRequestId } : {}),
      OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }],
    },
    orderBy: { approvedAt: 'desc' },
  });

  if (
    approvedRequest &&
    approvedRequest.bookQuantity === params.bookQuantity &&
    params.saleValueCents >= approvedRequest.requestedValueCents
  ) {
    return {
      approved: true,
      approvedById: approvedRequest.approvedByUserId || null,
      reason: approvedRequest.reason,
      pinUsed: Boolean(approvedRequest.pinCodeHash && params.priceOverridePin),
      consumedRequestId: approvedRequest.id,
    };
  }

  // 2. Verificar PIN offline de 6 dígitos (HMAC determinístico para ficha + qtd + valor)
  if (params.priceOverridePin && String(params.priceOverridePin).trim().length > 0) {
    const pinHash = hashPinForAudit(params.priceOverridePin);
    const now = new Date();
    const blockedReq = await params.tx.salePriceOverrideRequest.findFirst({
      where: {
        companyId: params.companyId,
        pinCodeHash: pinHash,
        status: { in: ['REJECTED', 'CANCELLED', 'CONSUMED'] },
      },
      orderBy: { updatedAt: 'desc' },
    });
    if (blockedReq) {
      return {
        approved: false,
        approvedById: null,
        reason: null,
        pinUsed: false,
        consumedRequestId: null,
      };
    }

    const latestPinReq = await params.tx.salePriceOverrideRequest.findFirst({
      where: {
        companyId: params.companyId,
        pinCodeHash: pinHash,
        status: 'APPROVED',
      },
      orderBy: { createdAt: 'desc' },
    });
    if (latestPinReq?.expiresAt && latestPinReq.expiresAt.getTime() <= now.getTime()) {
      return {
        approved: false,
        approvedById: null,
        reason: null,
        pinUsed: false,
        consumedRequestId: null,
      };
    }

    const check = verifyOfflinePriceOverridePin({
      pin: params.priceOverridePin,
      companyId: params.companyId,
      fichaRefs: [params.client.visibleCode, params.client.sequenceNumber, params.client.id],
      bookQuantity: params.bookQuantity,
      saleValueCents: params.saleValueCents,
    });
    if (check.valid) {
      return {
        approved: true,
        approvedById: latestPinReq?.approvedByUserId || null,
        reason:
          params.priceOverrideReason?.trim() ||
          latestPinReq?.reason ||
          `Liberação via PIN offline (${check.matchedRef})`,
        pinUsed: true,
        consumedRequestId: latestPinReq?.id || null,
      };
    }
  }

  return {
    approved: false,
    approvedById: null,
    reason: null,
    pinUsed: false,
    consumedRequestId: null,
  };
}

export async function updateAdminPriceOverridePin(params: {
  companyId: string;
  requestId: string;
  bookQuantity?: number;
  authorizedValueCents?: number;
  reason?: string;
  adminUserId: string;
  adminName: string;
  ipAddress?: string | null;
}) {
  const existing = await prisma.salePriceOverrideRequest.findFirst({
    where: { id: params.requestId, companyId: params.companyId },
  });
  if (!existing) {
    throw Object.assign(new Error('Liberação / PIN não encontrado.'), { status: 404 });
  }
  if (existing.status === 'CONSUMED') {
    throw Object.assign(new Error('Este PIN/liberação já foi utilizado em uma venda e não pode ser alterado.'), {
      status: 409,
    });
  }

  const nextQty =
    params.bookQuantity !== undefined
      ? Math.max(1, Math.min(100, Math.round(Number(params.bookQuantity))))
      : existing.bookQuantity;
  const nextCents =
    params.authorizedValueCents !== undefined
      ? Math.round(Number(params.authorizedValueCents))
      : existing.requestedValueCents;
  if (!Number.isFinite(nextCents) || nextCents <= 0) {
    throw Object.assign(new Error('Valor autorizado deve ser maior que zero.'), { status: 400 });
  }
  const nextReason =
    params.reason !== undefined && params.reason.trim().length >= 3
      ? params.reason.trim()
      : existing.reason;

  const client = await prisma.client.findFirst({
    where: {
      companyId: params.companyId,
      OR: [
        { id: existing.clientId },
        { visibleCode: { equals: existing.clientId, mode: 'insensitive' } },
        { sequenceNumber: { equals: existing.clientId, mode: 'insensitive' } },
      ],
    },
    select: { id: true, name: true, visibleCode: true, sequenceNumber: true },
  });

  const canonicalRef = client?.visibleCode || client?.sequenceNumber || existing.clientId;
  const dayBucketBrt = getBrtYmd();
  const newPin = computeOfflinePriceOverridePin({
    companyId: params.companyId,
    fichaRef: canonicalRef,
    bookQuantity: nextQty,
    authorizedValueCents: nextCents,
    dayBucketBrt,
  });
  const expiresAt = new Date(Date.now() + 36 * 60 * 60 * 1000);

  const updated = await prisma.salePriceOverrideRequest.update({
    where: { id: existing.id },
    data: {
      bookQuantity: nextQty,
      requestedValueCents: nextCents,
      reason: nextReason,
      status: 'APPROVED',
      approvedByUserId: params.adminUserId,
      approvedByName: params.adminName,
      approvedAt: new Date(),
      pinCodeHash: hashPinForAudit(newPin),
      expiresAt,
      rejectionReason: null,
    },
  });

  await recordOperationalAuditEvent({
    companyId: params.companyId,
    category: 'DISCOUNT',
    action: 'SALE_PRICE_OVERRIDE_PIN_UPDATED',
    entityType: 'SalePriceOverrideRequest',
    entityReference: canonicalRef,
    entityId: updated.id,
    previousValues: {
      bookQuantity: existing.bookQuantity,
      requestedValueCents: existing.requestedValueCents,
      reason: existing.reason,
    },
    newValues: {
      bookQuantity: nextQty,
      requestedValueCents: nextCents,
      reason: nextReason,
      pinHash: hashPinForAudit(newPin),
    },
    reason: nextReason,
    authorUserId: params.adminUserId,
    authorName: params.adminName,
    authorRole: 'ADMIN',
    ipAddress: params.ipAddress || null,
  });

  return {
    request: updated,
    pin: newPin,
    formattedPin: `${newPin.slice(0, 3)}-${newPin.slice(3)}`,
    fichaRef: canonicalRef,
    clientName: client?.name || null,
  };
}

export async function revokeOrDeleteAdminPriceOverridePin(params: {
  companyId: string;
  requestId: string;
  adminUserId: string;
  adminName: string;
  reason?: string | null;
  ipAddress?: string | null;
}) {
  const existing = await prisma.salePriceOverrideRequest.findFirst({
    where: { id: params.requestId, companyId: params.companyId },
  });
  if (!existing) {
    throw Object.assign(new Error('Liberação / PIN não encontrado.'), { status: 404 });
  }
  if (existing.status === 'CONSUMED') {
    throw Object.assign(new Error('Este PIN já foi utilizado em uma venda concluída e não pode ser excluído.'), {
      status: 409,
    });
  }

  const revokeReason = params.reason?.trim() || 'PIN revogado / excluído pela administração';
  const updated = await prisma.salePriceOverrideRequest.update({
    where: { id: existing.id },
    data: {
      status: 'CANCELLED',
      rejectionReason: revokeReason,
      approvedByUserId: params.adminUserId,
      approvedByName: params.adminName,
      expiresAt: new Date(),
    },
  });

  await recordOperationalAuditEvent({
    companyId: params.companyId,
    category: 'DISCOUNT',
    action: 'SALE_PRICE_OVERRIDE_PIN_REVOKED',
    entityType: 'SalePriceOverrideRequest',
    entityReference: `OVR-${existing.id.slice(0, 8)}`,
    entityId: existing.id,
    previousValues: { status: existing.status, requestedValueCents: existing.requestedValueCents },
    newValues: { status: 'CANCELLED' },
    reason: revokeReason,
    authorUserId: params.adminUserId,
    authorName: params.adminName,
    authorRole: 'ADMIN',
    ipAddress: params.ipAddress || null,
  });

  return { revoked: true, request: updated };
}
