-- Etapa 66: Prazo de alerta vermelho no lote opcional (flag liga/desliga + nullable) e desvinculação independente de SUPER_ADMIN
-- Migration 100% aditiva, idempotente e retrocompatível.

ALTER TABLE "CompanyOperationalConfig" ADD COLUMN IF NOT EXISTS "batchReturnAlertEnabled" BOOLEAN NOT NULL DEFAULT true;
ALTER TABLE "CompanyOperationalConfig" ALTER COLUMN "maxBatchReturnDays" DROP NOT NULL;

UPDATE "User" SET "companyId" = NULL WHERE "role" = 'SUPER_ADMIN' AND "companyId" IS NOT NULL;
