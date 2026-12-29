-- Etapa 69: Modelo Multi-Regime (Diário & Mensal Fox Fotos), Vale Funcionário com Assinatura,
-- Trava de Valor Mínimo × Quantidade (Online + PIN), Ajustes/Multas Assinadas e Cofre de PDFs (365 dias)
-- Migration 100% aditiva e idempotente (zero quebra na Hiper Photos / empresas existentes).

-- 1. User: campo opcional de Salário Base
ALTER TABLE "User"
  ADD COLUMN IF NOT EXISTS "baseSalaryCents" INTEGER;

-- 2. Sale: quantidade de books e auditoria de liberação de exceção de preço
ALTER TABLE "Sale"
  ADD COLUMN IF NOT EXISTS "bookQuantity" INTEGER NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS "priceOverrideApprovedById" TEXT,
  ADD COLUMN IF NOT EXISTS "priceOverrideReason" TEXT,
  ADD COLUMN IF NOT EXISTS "priceOverridePinUsed" BOOLEAN NOT NULL DEFAULT false;

-- 3. CompanyOperationalConfig: regime de fechamento, foto opcional, trava de mínimo e visibilidade
ALTER TABLE "CompanyOperationalConfig"
  ADD COLUMN IF NOT EXISTS "closingMode" TEXT NOT NULL DEFAULT 'DAILY',
  ADD COLUMN IF NOT EXISTS "closingCycleDay" INTEGER NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS "requireSaleReceiptPhoto" BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS "minBookSalePriceEnabled" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS "minBookSalePriceCents" INTEGER,
  ADD COLUMN IF NOT EXISTS "requireAdvanceSignature" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS "autoDeductAdvancesOnClosing" BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS "showMonthlyExtractToStaff" BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS "enableBaseSalaryField" BOOLEAN NOT NULL DEFAULT false;

-- 4. StaffAdvanceEntry: status de aprovação/assinatura, origem e vínculo com fechamento mensal / PDF
ALTER TABLE "StaffAdvanceEntry"
  ADD COLUMN IF NOT EXISTS "status" TEXT NOT NULL DEFAULT 'APPROVED',
  ADD COLUMN IF NOT EXISTS "originMode" TEXT NOT NULL DEFAULT 'ADMIN_IN_PERSON',
  ADD COLUMN IF NOT EXISTS "signedAt" TIMESTAMP(3),
  ADD COLUMN IF NOT EXISTS "signedByUserId" TEXT,
  ADD COLUMN IF NOT EXISTS "signedIp" TEXT,
  ADD COLUMN IF NOT EXISTS "approvedByUserId" TEXT,
  ADD COLUMN IF NOT EXISTS "approvedAt" TIMESTAMP(3),
  ADD COLUMN IF NOT EXISTS "rejectionReason" TEXT,
  ADD COLUMN IF NOT EXISTS "monthlyStaffClosingId" TEXT,
  ADD COLUMN IF NOT EXISTS "pdfDocumentId" TEXT;

CREATE INDEX IF NOT EXISTS "StaffAdvanceEntry_companyId_status_idx"
  ON "StaffAdvanceEntry"("companyId", "status");

-- 5. SalePriceOverrideRequest: solicitações online / auditoria de liberação de preço abaixo do mínimo
CREATE TABLE IF NOT EXISTS "SalePriceOverrideRequest" (
  "id" TEXT NOT NULL,
  "companyId" TEXT NOT NULL,
  "clientId" TEXT NOT NULL,
  "sellerId" TEXT NOT NULL,
  "bookQuantity" INTEGER NOT NULL DEFAULT 1,
  "requestedValueCents" INTEGER NOT NULL,
  "minimumRequiredCents" INTEGER NOT NULL,
  "reason" TEXT NOT NULL,
  "status" TEXT NOT NULL DEFAULT 'PENDING',
  "approvedByUserId" TEXT,
  "approvedByName" TEXT,
  "approvedAt" TIMESTAMP(3),
  "rejectionReason" TEXT,
  "pinCodeHash" TEXT,
  "saleId" TEXT,
  "expiresAt" TIMESTAMP(3),
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "SalePriceOverrideRequest_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "SalePriceOverrideRequest_companyId_fkey" FOREIGN KEY ("companyId") REFERENCES "Company"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "SalePriceOverrideRequest_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "SalePriceOverrideRequest_companyId_status_createdAt_idx"
  ON "SalePriceOverrideRequest"("companyId", "status", "createdAt");
CREATE INDEX IF NOT EXISTS "SalePriceOverrideRequest_companyId_clientId_sellerId_status_idx"
  ON "SalePriceOverrideRequest"("companyId", "clientId", "sellerId", "status");

-- 6. DailyCashRepasseProof: comprovação diária de depósito/repasse de espécie (100%) no modo mensal
CREATE TABLE IF NOT EXISTS "DailyCashRepasseProof" (
  "id" TEXT NOT NULL,
  "companyId" TEXT NOT NULL,
  "sellerId" TEXT NOT NULL,
  "referenceDate" TEXT NOT NULL,
  "expectedCashCents" INTEGER NOT NULL,
  "transferredCents" INTEGER NOT NULL,
  "retainedAsAdvanceCents" INTEGER NOT NULL DEFAULT 0,
  "receiptUrl" TEXT,
  "notes" TEXT,
  "status" TEXT NOT NULL DEFAULT 'PENDING_REVIEW',
  "reviewedByUserId" TEXT,
  "reviewedByName" TEXT,
  "reviewedAt" TIMESTAMP(3),
  "rejectionReason" TEXT,
  "advanceEntryId" TEXT,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "DailyCashRepasseProof_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "DailyCashRepasseProof_companyId_fkey" FOREIGN KEY ("companyId") REFERENCES "Company"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "DailyCashRepasseProof_sellerId_fkey" FOREIGN KEY ("sellerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "DailyCashRepasseProof_companyId_sellerId_referenceDate_idx"
  ON "DailyCashRepasseProof"("companyId", "sellerId", "referenceDate");
CREATE INDEX IF NOT EXISTS "DailyCashRepasseProof_companyId_status_createdAt_idx"
  ON "DailyCashRepasseProof"("companyId", "status", "createdAt");

-- 7. MonthlyStaffClosing: fechamento mensal consolidado por funcionário e ciclo editável
CREATE TABLE IF NOT EXISTS "MonthlyStaffClosing" (
  "id" TEXT NOT NULL,
  "companyId" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "profileRole" TEXT NOT NULL,
  "cycleKey" TEXT NOT NULL,
  "cycleStartDate" TIMESTAMP(3) NOT NULL,
  "cycleEndDate" TIMESTAMP(3) NOT NULL,
  "closingCycleDay" INTEGER NOT NULL DEFAULT 1,
  "status" TEXT NOT NULL DEFAULT 'CLOSED',
  "salesCount" INTEGER NOT NULL DEFAULT 0,
  "totalSalesCents" INTEGER NOT NULL DEFAULT 0,
  "cashSalesCents" INTEGER NOT NULL DEFAULT 0,
  "nonCashSalesCents" INTEGER NOT NULL DEFAULT 0,
  "grossCommissionCents" INTEGER NOT NULL DEFAULT 0,
  "baseSalaryCents" INTEGER NOT NULL DEFAULT 0,
  "bonusesCents" INTEGER NOT NULL DEFAULT 0,
  "extraDeductionsCents" INTEGER NOT NULL DEFAULT 0,
  "advancesDeductedCents" INTEGER NOT NULL DEFAULT 0,
  "netPayoutCents" INTEGER NOT NULL DEFAULT 0,
  "carryoverDebtCents" INTEGER NOT NULL DEFAULT 0,
  "notes" TEXT,
  "paymentNote" TEXT,
  "closedByUserId" TEXT,
  "closedByName" TEXT,
  "closedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "pdfDocumentId" TEXT,
  "idempotencyKey" TEXT,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "MonthlyStaffClosing_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "MonthlyStaffClosing_companyId_fkey" FOREIGN KEY ("companyId") REFERENCES "Company"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "MonthlyStaffClosing_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS "MonthlyStaffClosing_idempotencyKey_key"
  ON "MonthlyStaffClosing"("idempotencyKey");
CREATE UNIQUE INDEX IF NOT EXISTS "MonthlyStaffClosing_companyId_userId_cycleKey_key"
  ON "MonthlyStaffClosing"("companyId", "userId", "cycleKey");
CREATE INDEX IF NOT EXISTS "MonthlyStaffClosing_companyId_cycleKey_idx"
  ON "MonthlyStaffClosing"("companyId", "cycleKey");
CREATE INDEX IF NOT EXISTS "MonthlyStaffClosing_companyId_userId_cycleStartDate_idx"
  ON "MonthlyStaffClosing"("companyId", "userId", "cycleStartDate");

-- FK segura de StaffAdvanceEntry.monthlyStaffClosingId -> MonthlyStaffClosing.id
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'StaffAdvanceEntry_monthlyStaffClosingId_fkey'
  ) THEN
    ALTER TABLE "StaffAdvanceEntry"
      ADD CONSTRAINT "StaffAdvanceEntry_monthlyStaffClosingId_fkey"
      FOREIGN KEY ("monthlyStaffClosingId") REFERENCES "MonthlyStaffClosing"("id") ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;

-- 8. MonthlyClosingAdjustment: descontos extras (multas de trânsito, avarias) e bônus no acerto
CREATE TABLE IF NOT EXISTS "MonthlyClosingAdjustment" (
  "id" TEXT NOT NULL,
  "companyId" TEXT NOT NULL,
  "userId" TEXT NOT NULL,
  "cycleKey" TEXT NOT NULL,
  "monthlyStaffClosingId" TEXT,
  "type" TEXT NOT NULL,
  "category" TEXT NOT NULL,
  "description" TEXT NOT NULL,
  "occurrenceDate" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "amountCents" INTEGER NOT NULL,
  "attachmentUrl" TEXT,
  "requiresSignature" BOOLEAN NOT NULL DEFAULT true,
  "status" TEXT NOT NULL DEFAULT 'PENDING_STAFF_SIGNATURE',
  "signatureBase64" TEXT,
  "signedAt" TIMESTAMP(3),
  "signedByUserId" TEXT,
  "signedIp" TEXT,
  "pdfDocumentId" TEXT,
  "createdById" TEXT,
  "createdByName" TEXT,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT "MonthlyClosingAdjustment_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "MonthlyClosingAdjustment_companyId_fkey" FOREIGN KEY ("companyId") REFERENCES "Company"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "MonthlyClosingAdjustment_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "MonthlyClosingAdjustment_monthlyStaffClosingId_fkey" FOREIGN KEY ("monthlyStaffClosingId") REFERENCES "MonthlyStaffClosing"("id") ON DELETE SET NULL ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "MonthlyClosingAdjustment_companyId_userId_cycleKey_idx"
  ON "MonthlyClosingAdjustment"("companyId", "userId", "cycleKey");
CREATE INDEX IF NOT EXISTS "MonthlyClosingAdjustment_companyId_status_createdAt_idx"
  ON "MonthlyClosingAdjustment"("companyId", "status", "createdAt");

-- 9. StoredFinancialPdf: cofre de PDFs armazenados por 365 dias com autoexclusão e consulta por data
CREATE TABLE IF NOT EXISTS "StoredFinancialPdf" (
  "id" TEXT NOT NULL,
  "companyId" TEXT NOT NULL,
  "userId" TEXT,
  "documentType" TEXT NOT NULL,
  "referenceId" TEXT,
  "title" TEXT NOT NULL,
  "employeeName" TEXT NOT NULL,
  "referenceDate" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "amountCents" INTEGER,
  "storageKey" TEXT,
  "storageUrl" TEXT,
  "pdfBase64" TEXT,
  "metadata" JSONB,
  "sha256" TEXT,
  "sizeBytes" INTEGER NOT NULL DEFAULT 0,
  "createdById" TEXT,
  "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
  "expiresAt" TIMESTAMP(3) NOT NULL,
  CONSTRAINT "StoredFinancialPdf_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "StoredFinancialPdf_companyId_fkey" FOREIGN KEY ("companyId") REFERENCES "Company"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT "StoredFinancialPdf_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "StoredFinancialPdf_companyId_referenceDate_idx"
  ON "StoredFinancialPdf"("companyId", "referenceDate");
CREATE INDEX IF NOT EXISTS "StoredFinancialPdf_companyId_userId_referenceDate_idx"
  ON "StoredFinancialPdf"("companyId", "userId", "referenceDate");
CREATE INDEX IF NOT EXISTS "StoredFinancialPdf_companyId_documentType_referenceDate_idx"
  ON "StoredFinancialPdf"("companyId", "documentType", "referenceDate");
CREATE INDEX IF NOT EXISTS "StoredFinancialPdf_expiresAt_idx"
  ON "StoredFinancialPdf"("expiresAt");
