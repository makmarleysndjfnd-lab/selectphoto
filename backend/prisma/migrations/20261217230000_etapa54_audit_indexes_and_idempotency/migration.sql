-- Etapa 54 (Auditoria Forense · Onda 2.2):
-- Migration 100% aditiva e idempotente para índices multi-tenant, deduplicação de webhooks Asaas e idempotência de DailyClosing.

-- 1. DailyClosing: adicionar companyId e idempotencyKey opcionais
ALTER TABLE "DailyClosing" ADD COLUMN IF NOT EXISTS "companyId" TEXT;
ALTER TABLE "DailyClosing" ADD COLUMN IF NOT EXISTS "idempotencyKey" TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS "DailyClosing_idempotencyKey_key" ON "DailyClosing"("idempotencyKey");
CREATE INDEX IF NOT EXISTS "DailyClosing_companyId_sellerId_date_idx" ON "DailyClosing"("companyId", "sellerId", "date");

-- 2. AsaasWebhookEvent: limpar eventuais duplicatas históricas (companyId, eventId) antes do índice único
WITH ranked AS (
  SELECT "id",
         ROW_NUMBER() OVER (
           PARTITION BY "companyId", "eventId"
           ORDER BY "processed" DESC, "createdAt" ASC
         ) AS rn
  FROM "AsaasWebhookEvent"
  WHERE "companyId" IS NOT NULL AND "eventId" IS NOT NULL
)
DELETE FROM "AsaasWebhookEvent"
WHERE "id" IN (SELECT "id" FROM ranked WHERE rn > 1);

CREATE UNIQUE INDEX IF NOT EXISTS "AsaasWebhookEvent_companyId_eventId_key" ON "AsaasWebhookEvent"("companyId", "eventId");

-- 3. Índices compostos liderados por companyId para tabelas de alto crescimento (anti-SeqScan / anti-OOM)
CREATE INDEX IF NOT EXISTS "Client_companyId_bookStatus_idx" ON "Client"("companyId", "bookStatus");
CREATE INDEX IF NOT EXISTS "Client_companyId_batchId_idx" ON "Client"("companyId", "batchId");
CREATE INDEX IF NOT EXISTS "Client_companyId_photographerId_idx" ON "Client"("companyId", "photographerId");
CREATE INDEX IF NOT EXISTS "Client_companyId_createdAt_idx" ON "Client"("companyId", "createdAt");

CREATE INDEX IF NOT EXISTS "Appointment_clientId_date_idx" ON "Appointment"("clientId", "date");
CREATE INDEX IF NOT EXISTS "Appointment_responsibleId_date_idx" ON "Appointment"("responsibleId", "date");

CREATE INDEX IF NOT EXISTS "Sale_companyId_date_idx" ON "Sale"("companyId", "date");
CREATE INDEX IF NOT EXISTS "Sale_companyId_sellerId_date_idx" ON "Sale"("companyId", "sellerId", "date");
CREATE INDEX IF NOT EXISTS "Sale_companyId_clientId_idx" ON "Sale"("companyId", "clientId");
CREATE INDEX IF NOT EXISTS "Sale_companyId_saleStatus_idx" ON "Sale"("companyId", "saleStatus");

CREATE INDEX IF NOT EXISTS "NonSale_companyId_date_idx" ON "NonSale"("companyId", "date");
CREATE INDEX IF NOT EXISTS "NonSale_companyId_sellerId_date_idx" ON "NonSale"("companyId", "sellerId", "date");
CREATE INDEX IF NOT EXISTS "NonSale_companyId_clientId_idx" ON "NonSale"("companyId", "clientId");

CREATE INDEX IF NOT EXISTS "Cost_companyId_date_idx" ON "Cost"("companyId", "date");
CREATE INDEX IF NOT EXISTS "Cost_companyId_status_idx" ON "Cost"("companyId", "status");
CREATE INDEX IF NOT EXISTS "Cost_companyId_userId_idx" ON "Cost"("companyId", "userId");

CREATE INDEX IF NOT EXISTS "BookBatch_companyId_status_idx" ON "BookBatch"("companyId", "status");
CREATE INDEX IF NOT EXISTS "BookBatch_companyId_date_idx" ON "BookBatch"("companyId", "date");

CREATE INDEX IF NOT EXISTS "Notification_companyId_recipientId_status_idx" ON "Notification"("companyId", "recipientId", "status");
CREATE INDEX IF NOT EXISTS "Notification_recipientId_createdAt_idx" ON "Notification"("recipientId", "createdAt");

CREATE INDEX IF NOT EXISTS "CreditInstallment_status_dueDate_idx" ON "CreditInstallment"("status", "dueDate");
