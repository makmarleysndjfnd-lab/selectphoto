-- Etapa 59: Módulos Personalizáveis por Empresa (Feature Flags & Presets)
-- Migration 100% aditiva, idempotente e retrocompatível: empresas existentes permanecem em FULL (featureFlags = NULL => tudo ativo).

ALTER TABLE "Company" ADD COLUMN IF NOT EXISTS "planPreset" TEXT NOT NULL DEFAULT 'FULL';
ALTER TABLE "Company" ADD COLUMN IF NOT EXISTS "featureFlags" JSONB;
