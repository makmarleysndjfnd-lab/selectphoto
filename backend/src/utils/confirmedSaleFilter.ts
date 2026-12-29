import { Prisma } from '@prisma/client';

/**
 * Helper centralizado (Etapa 69) para determinar se uma venda é considerada
 * confirmada/válida nos cálculos de estatísticas, fluxo de caixa, fechamento
 * de cidade, fechamento diário e fechamento mensal.
 *
 * - Quando `requireSaleReceiptPhoto === true` (Hiper Photos): exige `receiptUrl != null`
 *   (comportamento 100% idêntico ao legado).
 * - Quando `requireSaleReceiptPhoto === false` (Fox Fotos / maquininha integrada):
 *   considera vendas com `status === 'PRONTO'` OU `receiptUrl != null`.
 */
export function buildConfirmedSaleWhere(
  companyId: string | null | undefined,
  requireSaleReceiptPhoto: boolean
): Prisma.SaleWhereInput {
  const base: Prisma.SaleWhereInput = {
    ...(companyId ? { companyId } : {}),
    saleStatus: { not: 'CANCELLED' },
  };
  if (requireSaleReceiptPhoto) {
    return {
      ...base,
      receiptUrl: { not: null },
    };
  }
  return {
    ...base,
    OR: [{ receiptUrl: { not: null } }, { status: 'PRONTO' }],
  };
}

export function isSaleConfirmedForCompany(
  sale: { receiptUrl?: string | null; status?: string | null },
  requireSaleReceiptPhoto: boolean
): boolean {
  if (Boolean(sale.receiptUrl)) return true;
  if (!requireSaleReceiptPhoto && String(sale.status || '').toUpperCase() === 'PRONTO') {
    return true;
  }
  return false;
}
