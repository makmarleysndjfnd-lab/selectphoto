import { GoogleGenAI } from '@google/genai';
import { prisma } from './prisma';
import { decryptSecret, validateExternalUrl } from './vaultService';
import { isExternalServicesDisabled } from '../utils/externalServices';

export const DEFAULT_GEMINI_SEARCH_MODEL = 'gemini-2.5-flash';

export const GEMINI_FALLBACK_CANDIDATES = [
  'gemini-2.5-flash',
  'gemini-2.5-flash-lite',
  'gemini-2.0-flash',
  'gemini-2.0-flash-lite',
];

export const GEMINI_MODEL_COOLDOWN_MS = 180_000;

export interface GeminiModelCooldownEntry {
  modelId: string;
  reason: 'UNAVAILABLE' | 'TIMEOUT';
  until: number;
  lastFailedAt: number;
  failCount: number;
}

const modelCooldownRegistry = new Map<string, GeminiModelCooldownEntry>();

function pruneExpiredCooldowns(now: number = Date.now()): void {
  for (const [id, entry] of modelCooldownRegistry.entries()) {
    if (entry.until <= now) {
      modelCooldownRegistry.delete(id);
    }
  }
}

export function recordGeminiModelCooldown(
  modelId: string,
  reason: 'UNAVAILABLE' | 'TIMEOUT',
  durationMs: number = GEMINI_MODEL_COOLDOWN_MS,
  now: number = Date.now()
): GeminiModelCooldownEntry | null {
  const cleanId = normalizeGeminiModelId(modelId);
  if (!cleanId) return null;
  pruneExpiredCooldowns(now);
  const safeDuration = Math.max(1, Math.trunc(durationMs));
  const prev = modelCooldownRegistry.get(cleanId);
  const entry: GeminiModelCooldownEntry = {
    modelId: cleanId,
    reason,
    until: now + safeDuration,
    lastFailedAt: now,
    failCount: prev && prev.until > now ? prev.failCount + 1 : 1,
  };
  modelCooldownRegistry.set(cleanId, entry);
  return entry;
}

export function isGeminiModelInCooldown(
  modelId: string,
  now: number = Date.now()
): boolean {
  const cleanId = normalizeGeminiModelId(modelId);
  if (!cleanId) return false;
  const entry = modelCooldownRegistry.get(cleanId);
  if (!entry) return false;
  return entry.until > now;
}

export function getGeminiModelCooldownInfo(
  modelId: string,
  now: number = Date.now()
): {
  inCooldown: boolean;
  until: number | null;
  remainingMs: number;
  reason: 'UNAVAILABLE' | 'TIMEOUT' | null;
  failCount: number;
} {
  const cleanId = normalizeGeminiModelId(modelId);
  if (!cleanId) {
    return { inCooldown: false, until: null, remainingMs: 0, reason: null, failCount: 0 };
  }
  const entry = modelCooldownRegistry.get(cleanId);
  if (!entry || entry.until <= now) {
    return { inCooldown: false, until: null, remainingMs: 0, reason: null, failCount: 0 };
  }
  return {
    inCooldown: true,
    until: entry.until,
    remainingMs: Math.max(0, entry.until - now),
    reason: entry.reason,
    failCount: entry.failCount,
  };
}

export function clearGeminiModelCooldown(modelId: string): void {
  const cleanId = normalizeGeminiModelId(modelId);
  if (cleanId) {
    modelCooldownRegistry.delete(cleanId);
  }
}

export function clearGeminiModelCooldowns(): void {
  modelCooldownRegistry.clear();
}

export function listActiveGeminiModelCooldowns(
  now: number = Date.now()
): GeminiModelCooldownEntry[] {
  const active: GeminiModelCooldownEntry[] = [];
  for (const [, entry] of modelCooldownRegistry.entries()) {
    if (entry.until > now) {
      active.push({ ...entry });
    }
  }
  return active;
}

export interface GeminiModelDescriptor {
  id: string;
  name: string;
  displayName: string;
  supportedMethods: string[];
  recommended: boolean;
}

export interface GeminiClientLike {
  models: {
    generateContent(params: any): Promise<any>;
    list?(params?: any): Promise<any>;
  };
}

let testGeminiClientOverride: ((apiKey: string) => GeminiClientLike) | null = null;

export function setGeminiClientOverrideForTests(
  factory: ((apiKey: string) => GeminiClientLike) | null
): void {
  testGeminiClientOverride = factory;
}

export function getGeminiClientOverrideForTests(): ((apiKey: string) => GeminiClientLike) | null {
  return testGeminiClientOverride;
}

export function hasGeminiBaseUrlOverride(): boolean {
  return Boolean(
    process.env.NODE_ENV === 'test' &&
      process.env.GEMINI_API_BASE_URL_OVERRIDE &&
      /^https?:\/\/(127\.0\.0\.1|localhost):\d+\/?$/.test(
        process.env.GEMINI_API_BASE_URL_OVERRIDE.trim()
      )
  );
}

export function createGoogleGenAiClient(
  apiKey: string,
  extraFactory?: ((apiKey: string) => GeminiClientLike) | null
): GeminiClientLike {
  if (extraFactory) return extraFactory(apiKey);
  if (testGeminiClientOverride) return testGeminiClientOverride(apiKey);
  if (hasGeminiBaseUrlOverride()) {
    return new GoogleGenAI({
      apiKey,
      httpOptions: { baseUrl: getGeminiApiBaseUrl() },
    } as any);
  }
  return new GoogleGenAI({ apiKey });
}

export function getGeminiApiBaseUrl(): string {
  if (
    process.env.NODE_ENV === 'test' &&
    process.env.GEMINI_API_BASE_URL_OVERRIDE &&
    /^https?:\/\/(127\.0\.0\.1|localhost):\d+\/?$/.test(
      process.env.GEMINI_API_BASE_URL_OVERRIDE.trim()
    )
  ) {
    return process.env.GEMINI_API_BASE_URL_OVERRIDE.trim().replace(/\/+$/, '');
  }
  return 'https://generativelanguage.googleapis.com';
}

export function normalizeGeminiModelId(raw: unknown): string {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s.replace(/^models\//i, '').trim();
}

export function extractGeminiHttpStatus(err: any): number | null {
  const direct =
    err?.status ??
    err?.statusCode ??
    err?.httpStatus ??
    err?.code ??
    err?.response?.status;
  if (typeof direct === 'number' && Number.isFinite(direct)) return direct;
  const msg = String(err?.message || '');
  const match = msg.match(/\b(400|401|403|404|429|500|502|503|504)\b/);
  return match ? Number(match[1]) : null;
}

export function isGeminiModelNotFoundError(err: any): boolean {
  const status = extractGeminiHttpStatus(err);
  if (status === 404) return true;
  const rawStatus = String(err?.statusText || err?.error?.status || '').toUpperCase();
  if (rawStatus === 'NOT_FOUND') return true;
  const msg = String(err?.message || '');
  return (
    /NOT_FOUND/i.test(msg) ||
    /no longer available/i.test(msg) ||
    /not found for API version/i.test(msg) ||
    /models\/[\w.-]+\s+is not found/i.test(msg) ||
    /model[^\n]*not supported for generateContent/i.test(msg)
  );
}

export function getModelPriorityScore(modelId: string): number {
  const lower = String(modelId || '').trim().toLowerCase();
  if (!lower) return -1000;

  // Exclui modelos especializados não-texto / imagem / vídeo / TTS / áudio / transcrição
  if (
    lower.includes('embedding') ||
    lower.includes('aqa') ||
    lower.includes('imagen') ||
    lower.includes('veo') ||
    lower.includes('native-audio') ||
    lower.includes('robotics') ||
    lower.includes('computer-use') ||
    lower.includes('-tts') ||
    lower.includes('-image') ||
    lower.includes('transcribe')
  ) {
    return -1000;
  }

  // Rebaixamento explícito de variantes 3.7 e 3.8 (alta latência 35s-101s e alto índice de 503)
  if (/^gemini-3\.8\b/i.test(lower)) {
    return lower.includes('flash') ? 2150 : 2050;
  }
  if (/^gemini-3\.7\b/i.test(lower)) {
    return lower.includes('flash') ? 2350 : 2250;
  }

  // Topo absoluto: modelos GA estáveis de baixa latência (2.5-flash -> 2.5-flash-lite -> 2.0-flash)
  if (/^gemini-2\.5-flash$/i.test(lower)) return 10000;
  if (/^gemini-2\.5-flash(?!.*(?:lite|preview))/i.test(lower)) return 9700;
  if (/^gemini-2\.5-flash-lite(?!.*preview)/i.test(lower)) return 9400;
  if (/^gemini-2\.0-flash$/i.test(lower)) return 9000;
  if (/^gemini-2\.0-flash(?!.*(?:lite|preview))/i.test(lower)) return 8900;
  if (/^gemini-2\.0-flash-lite(?!.*preview)/i.test(lower)) return 8700;
  if (/^gemini-flash-latest$/i.test(lower)) return 8400;
  if (/^gemini-flash-lite-latest$/i.test(lower)) return 8200;
  if (lower.startsWith('gemini-') && lower.includes('flash-lite') && !lower.includes('preview') && !/^gemini-3/i.test(lower)) {
    return 7800;
  }

  // Modelos preview / experimentais ficam abaixo dos modelos GA estáveis
  if (/^gemini-3(?:\.0)?-flash(?!.*preview)/i.test(lower)) return 7200;
  if (/^gemini-3-flash-preview$/i.test(lower)) return 6800;
  if (/^gemini-3\.5-flash-lite/i.test(lower)) return 6600;
  if (/^gemini-3(?:\.\d+)?-flash-lite/i.test(lower)) return 6500;
  if (/^gemini-3\.5-flash/i.test(lower)) return 6400;
  if (/^gemini-3\.6-flash/i.test(lower)) return 6300;
  if (/^gemini-3.*flash/i.test(lower)) return 6100;
  if (lower.startsWith('gemini-') && lower.includes('flash-lite')) return 6050;
  if (lower.startsWith('gemini-') && lower.includes('flash')) return 6000;

  // Modelos Pro como fallback secundário antes das variantes 3.7/3.8 instáveis
  if (/^gemini-3.*pro/i.test(lower)) return 4500;
  if (/^gemini-2\.5-pro/i.test(lower)) return 4200;
  if (lower.startsWith('gemini-') && lower.includes('pro')) return 3500;

  if (lower.startsWith('gemini-')) return 1000;
  return -100;
}

export function getEffectiveModelScore(
  modelId: string,
  now: number = Date.now()
): number {
  const baseScore = getModelPriorityScore(modelId);
  if (baseScore < 0) return baseScore;
  if (isGeminiModelInCooldown(modelId, now)) {
    return baseScore - 20000;
  }
  return baseScore;
}

export function getGeminiModelFamily(modelId: string): string {
  const lower = normalizeGeminiModelId(modelId).toLowerCase();
  if (/^gemini-3\.[78]\b/.test(lower)) return 'gemini-3-unstable';
  if (/^gemini-3.*flash-lite/.test(lower)) return 'gemini-3-flash-lite';
  if (/^gemini-3(?:\.0)?-flash/.test(lower)) return 'gemini-3-flash';
  if (/^gemini-3\.\d+-flash/.test(lower)) return 'gemini-3x-flash';
  if (/^gemini-2\.5-flash-lite/.test(lower)) return 'gemini-2.5-flash-lite';
  if (/^gemini-2\.5-flash/.test(lower)) return 'gemini-2.5-flash';
  if (/^gemini-2\.0-flash-lite/.test(lower)) return 'gemini-2.0-flash-lite';
  if (/^gemini-2\.0-flash/.test(lower)) return 'gemini-2.0-flash';
  if (/^gemini-flash-lite/.test(lower)) return 'gemini-flash-lite-latest';
  if (/^gemini-flash/.test(lower)) return 'gemini-flash-latest';
  if (lower.includes('pro')) return 'gemini-pro';
  return 'gemini-other';
}

export function rankAndFilterGeminiModels(
  rawItems: any[],
  now: number = Date.now()
): GeminiModelDescriptor[] {
  const dedup = new Map<string, GeminiModelDescriptor>();

  for (const item of rawItems) {
    if (!item || typeof item !== 'object') continue;
    const rawName = String(item.name || item.id || '').trim();
    const id = normalizeGeminiModelId(rawName);
    if (!id) continue;

    const methodsRaw: string[] = Array.isArray(item.supportedActions)
      ? item.supportedActions
      : Array.isArray(item.supportedGenerationMethods)
        ? item.supportedGenerationMethods
        : [];
    const supportedMethods = methodsRaw.map((m) => String(m).trim()).filter(Boolean);

    // Quando a API informa métodos suportados, exigir generateContent
    if (
      supportedMethods.length > 0 &&
      !supportedMethods.some((m) => m.toLowerCase() === 'generatecontent')
    ) {
      continue;
    }

    const score = getModelPriorityScore(id);
    if (score < 0) continue;

    if (!dedup.has(id)) {
      dedup.set(id, {
        id,
        name: rawName || `models/${id}`,
        displayName: String(item.displayName || id).trim(),
        supportedMethods,
        recommended: false,
      });
    }
  }

  const sorted = Array.from(dedup.values()).sort((a, b) => {
    const scoreDiff = getEffectiveModelScore(b.id, now) - getEffectiveModelScore(a.id, now);
    if (scoreDiff !== 0) return scoreDiff;
    return a.id.localeCompare(b.id);
  });

  if (sorted.length > 0) {
    sorted[0].recommended = true;
  }

  return sorted;
}

export async function listAvailableGeminiModels(params: {
  apiKey: string;
  aiClient?: GeminiClientLike | null;
  timeoutMs?: number;
}): Promise<GeminiModelDescriptor[]> {
  const { apiKey, aiClient, timeoutMs = 8000 } = params;
  const cleanKey = String(apiKey || '').trim();
  if (!cleanKey) return [];

  const collected: any[] = [];

  // 1. Tenta via SDK @google/genai (ou cliente injetado em teste) quando suportar models.list()
  const effectiveClient =
    aiClient ??
    (testGeminiClientOverride ? testGeminiClientOverride(cleanKey) : null);

  if (effectiveClient?.models && typeof effectiveClient.models.list === 'function') {
    try {
      const listResp: any = await effectiveClient.models.list();
      if (Array.isArray(listResp)) {
        collected.push(...listResp);
      } else if (Array.isArray(listResp?.models)) {
        collected.push(...listResp.models);
      } else if (Array.isArray(listResp?.page)) {
        collected.push(...listResp.page);
      } else if (listResp && typeof listResp[Symbol.asyncIterator] === 'function') {
        for await (const m of listResp) {
          collected.push(m);
          if (collected.length >= 200) break;
        }
      }
      const ranked = rankAndFilterGeminiModels(collected);
      if (ranked.length > 0) return ranked;
    } catch {
      // Continua para tentativa via REST v1beta se aplicável
    }
  }

  // Em ambiente de teste isolado sem base URL override e sem mock REST, não faz chamadas externas
  const hasRestOverride = Boolean(
    process.env.NODE_ENV === 'test' &&
      process.env.GEMINI_API_BASE_URL_OVERRIDE &&
      /^https?:\/\/(127\.0\.0\.1|localhost):\d+\/?$/.test(
        process.env.GEMINI_API_BASE_URL_OVERRIDE.trim()
      )
  );

  if (isExternalServicesDisabled() && !hasRestOverride) {
    return rankAndFilterGeminiModels(
      GEMINI_FALLBACK_CANDIDATES.map((id) => ({
        name: `models/${id}`,
        displayName: id,
        supportedGenerationMethods: ['generateContent'],
      }))
    );
  }

  // 2. Consulta direta REST v1beta/models?key=...
  const baseUrl = getGeminiApiBaseUrl();
  if (baseUrl.startsWith('https://')) {
    const check = await validateExternalUrl(baseUrl);
    if (!check.valid) {
      throw new Error(check.error || 'Endpoint Gemini não autorizado.');
    }
  }

  const endpoint = `${baseUrl}/v1beta/models?key=${encodeURIComponent(cleanKey)}&pageSize=100`;
  const resp = await fetch(endpoint, {
    method: 'GET',
    headers: { 'User-Agent': 'LumoraPlatform/2.0' },
    signal: AbortSignal.timeout(timeoutMs),
  });

  if (!resp.ok) {
    const errText = await resp.text().catch(() => '');
    const err: any = new Error(
      `Falha ao listar modelos Gemini (HTTP ${resp.status}): ${errText.slice(0, 200)}`
    );
    err.status = resp.status;
    throw err;
  }

  const data: any = await resp.json().catch(() => ({}));
  const modelsArr = Array.isArray(data?.models) ? data.models : [];
  const ranked = rankAndFilterGeminiModels(modelsArr);
  if (ranked.length > 0) return ranked;

  return [];
}

export async function getCompanyGeminiMetadata(companyId?: string | null): Promise<{
  geminiModel: string | null;
  geminiFallbackModel: string | null;
  hasFallbackKey: boolean;
  fallbackMaskedKey: string | null;
  fallbackApiKey: string | null;
  availableModels: string[];
}> {
  if (!companyId) {
    return {
      geminiModel: null,
      geminiFallbackModel: null,
      hasFallbackKey: false,
      fallbackMaskedKey: null,
      fallbackApiKey: null,
      availableModels: [],
    };
  }

  const integ = await prisma.companyIntegration.findFirst({
    where: {
      companyId,
      category: 'AI_RESEARCH',
      provider: 'GEMINI',
      scope: { not: 'PLATFORM_SHARED' },
    },
    orderBy: { updatedAt: 'desc' },
    select: { configMetadata: true },
  });

  const meta =
    integ?.configMetadata && typeof integ.configMetadata === 'object'
      ? (integ.configMetadata as Record<string, any>)
      : {};

  const savedModel = normalizeGeminiModelId(meta.geminiModel);
  const savedFallbackModel = normalizeGeminiModelId(meta.geminiFallbackModel);
  const availableModels = Array.isArray(meta.detectedGeminiModels)
    ? meta.detectedGeminiModels
        .map((m: unknown) => normalizeGeminiModelId(m))
        .filter(Boolean)
    : [];

  let fallbackApiKey: string | null = null;
  if (
    typeof meta.encryptedFallbackApiKey === 'string' &&
    meta.encryptedFallbackApiKey &&
    typeof meta.fallbackApiKeyIv === 'string' &&
    typeof meta.fallbackApiKeyTag === 'string'
  ) {
    try {
      const decrypted = decryptSecret(
        meta.encryptedFallbackApiKey,
        meta.fallbackApiKeyIv,
        meta.fallbackApiKeyTag
      );
      if (decrypted && decrypted.trim()) {
        fallbackApiKey = decrypted.trim();
      }
    } catch {
      fallbackApiKey = null;
    }
  }

  const fallbackMaskedKey =
    typeof meta.fallbackApiKeyMasked === 'string' && meta.fallbackApiKeyMasked.trim()
      ? meta.fallbackApiKeyMasked.trim()
      : null;

  return {
    geminiModel: savedModel || null,
    geminiFallbackModel: savedFallbackModel || null,
    hasFallbackKey: Boolean(fallbackApiKey || fallbackMaskedKey),
    fallbackMaskedKey,
    fallbackApiKey,
    availableModels,
  };
}

export async function persistCompanyGeminiModel(
  companyId: string | null | undefined,
  geminiModel: string,
  availableModels?: GeminiModelDescriptor[]
): Promise<void> {
  if (!companyId) return;
  const cleanModel = normalizeGeminiModelId(geminiModel);
  if (!cleanModel) return;

  const existing = await prisma.companyIntegration.findFirst({
    where: {
      companyId,
      category: 'AI_RESEARCH',
      provider: 'GEMINI',
      scope: { not: 'PLATFORM_SHARED' },
    },
    orderBy: { updatedAt: 'desc' },
  });

  if (!existing) return;

  const prevMeta =
    existing.configMetadata && typeof existing.configMetadata === 'object'
      ? { ...(existing.configMetadata as Record<string, any>) }
      : {};

  const nextMeta: Record<string, any> = {
    ...prevMeta,
    geminiModel: cleanModel,
    geminiModelValidatedAt: new Date().toISOString(),
  };

  if (Array.isArray(availableModels) && availableModels.length > 0) {
    nextMeta.detectedGeminiModels = availableModels.map((m) => m.id).slice(0, 20);
  }

  await prisma.companyIntegration.update({
    where: { id: existing.id },
    data: { configMetadata: nextMeta },
  });
}

export async function resolveActiveGeminiModel(params: {
  companyId?: string | null;
  apiKey: string;
  aiClient?: GeminiClientLike | null;
  forceDiscover?: boolean;
  now?: number;
}): Promise<{
  model: string;
  candidates: string[];
  availableModels: GeminiModelDescriptor[];
  fromSavedConfig: boolean;
}> {
  const { companyId, apiKey, aiClient, forceDiscover = false, now = Date.now() } = params;
  const saved = await getCompanyGeminiMetadata(companyId);

  if (saved.geminiModel && !forceDiscover) {
    const savedInCooldown = isGeminiModelInCooldown(saved.geminiModel, now);
    const extraPool = [...saved.availableModels, ...GEMINI_FALLBACK_CANDIDATES]
      .map((m) => normalizeGeminiModelId(m))
      .filter((m) => m && m !== saved.geminiModel && getModelPriorityScore(m) >= 0);

    const uniqueSortedExtras = Array.from(new Set(extraPool)).sort(
      (a, b) => getEffectiveModelScore(b, now) - getEffectiveModelScore(a, now)
    );

    if (!savedInCooldown) {
      return {
        model: saved.geminiModel,
        candidates: [saved.geminiModel, ...uniqueSortedExtras],
        availableModels: [],
        fromSavedConfig: true,
      };
    }

    // Modelo salvo está em cooldown (503/timeout nos últimos 180s):
    // promove temporariamente o próximo candidato rápido e saudável
    const healthyCandidate = uniqueSortedExtras.find((m) => !isGeminiModelInCooldown(m, now));
    if (healthyCandidate) {
      const ordered = [
        ...uniqueSortedExtras.filter((m) => !isGeminiModelInCooldown(m, now)),
        saved.geminiModel,
        ...uniqueSortedExtras.filter((m) => isGeminiModelInCooldown(m, now)),
      ];
      return {
        model: healthyCandidate,
        candidates: ordered,
        availableModels: [],
        fromSavedConfig: false,
      };
    }

    return {
      model: saved.geminiModel,
      candidates: [saved.geminiModel, ...uniqueSortedExtras],
      availableModels: [],
      fromSavedConfig: true,
    };
  }

  let availableModels: GeminiModelDescriptor[] = [];
  try {
    availableModels = await listAvailableGeminiModels({ apiKey, aiClient });
  } catch {
    availableModels = [];
  }

  const rawPool: string[] = [];
  for (const m of availableModels) {
    if (!rawPool.includes(m.id)) rawPool.push(m.id);
  }
  if (saved.geminiModel && !rawPool.includes(saved.geminiModel)) {
    rawPool.push(saved.geminiModel);
  }
  for (const fallback of GEMINI_FALLBACK_CANDIDATES) {
    if (!rawPool.includes(fallback)) rawPool.push(fallback);
  }

  const candidateIds = rawPool.sort(
    (a, b) => getEffectiveModelScore(b, now) - getEffectiveModelScore(a, now)
  );

  const primary = candidateIds[0] || DEFAULT_GEMINI_SEARCH_MODEL;

  return {
    model: primary,
    candidates: candidateIds,
    availableModels,
    fromSavedConfig: false,
  };
}

export type GeminiPlanRole = 'PRIMARY' | 'FALLBACK_MODEL' | 'BACKUP_KEY';

export interface GeminiExecutionStep {
  apiKey: string;
  keySource: 'PRIMARY' | 'BACKUP';
  model: string;
  planRole: GeminiPlanRole;
  maskedKey?: string | null;
}

export interface GeminiAttemptSummary {
  planRole: GeminiPlanRole;
  keySource: 'PRIMARY' | 'BACKUP';
  model: string;
  success: boolean;
  httpStatus: number | null;
  errorReason?: string;
}

export function isGeminiFailoverableError(err: any): {
  failover: boolean;
  reason: 'RATE_LIMIT' | 'UNAVAILABLE' | 'MODEL_NOT_FOUND' | 'TIMEOUT' | null;
  httpStatus: number | null;
} {
  const status = extractGeminiHttpStatus(err);
  const rawStatus = String(err?.statusText || err?.error?.status || '').toUpperCase();
  const msg = String(err?.message || err?.error?.message || '');

  if (
    status === 429 ||
    rawStatus === 'RESOURCE_EXHAUSTED' ||
    /RESOURCE_EXHAUSTED|too many requests|rate.?limit|quota exceeded/i.test(msg)
  ) {
    return { failover: true, reason: 'RATE_LIMIT', httpStatus: 429 };
  }

  if (
    status === 503 ||
    status === 502 ||
    status === 504 ||
    rawStatus === 'UNAVAILABLE' ||
    rawStatus === 'OVERLOADED' ||
    /UNAVAILABLE|OVERLOADED|high demand|overloaded|service unavailable|bad gateway|gateway timeout/i.test(msg)
  ) {
    return {
      failover: true,
      reason: 'UNAVAILABLE',
      httpStatus: status && [502, 503, 504].includes(status) ? status : 503,
    };
  }

  if (isGeminiModelNotFoundError(err)) {
    return { failover: true, reason: 'MODEL_NOT_FOUND', httpStatus: 404 };
  }

  if (
    err?.name === 'AbortError' ||
    err?.name === 'TimeoutError' ||
    /timeout|timed out|ETIMEDOUT|ECONNRESET|AbortError|AI_TIMEOUT/i.test(msg)
  ) {
    return { failover: true, reason: 'TIMEOUT', httpStatus: status || 504 };
  }

  return { failover: false, reason: null, httpStatus: status };
}

export function pickDiverseLevel3Candidates(
  primaryModel: string,
  fallbackModel: string | null,
  detectedModels: string[],
  maxCount: number = 3,
  now: number = Date.now()
): string[] {
  const excluded = new Set([primaryModel, fallbackModel].filter(Boolean));
  const poolRaw = [...detectedModels, ...GEMINI_FALLBACK_CANDIDATES]
    .map((m) => normalizeGeminiModelId(m))
    .filter((m) => Boolean(m) && !excluded.has(m) && getModelPriorityScore(m) >= 0);

  const uniquePool = Array.from(new Set(poolRaw)).sort((a, b) => {
    const scoreDiff = getEffectiveModelScore(b, now) - getEffectiveModelScore(a, now);
    if (scoreDiff !== 0) return scoreDiff;
    return a.localeCompare(b);
  });

  const usedFamilies = new Set<string>(
    [primaryModel, fallbackModel].filter((m): m is string => Boolean(m)).map(getGeminiModelFamily)
  );

  const picked: string[] = [];

  // Passada 1: máxima diversidade de família (1 variante por família não utilizada ainda)
  for (const candidate of uniquePool) {
    if (picked.length >= maxCount) break;
    const family = getGeminiModelFamily(candidate);
    if (!usedFamilies.has(family)) {
      usedFamilies.add(family);
      picked.push(candidate);
    }
  }

  // Passada 2: se faltarem slots até maxCount, preenche com os melhores candidatos restantes
  for (const candidate of uniquePool) {
    if (picked.length >= maxCount) break;
    if (!picked.includes(candidate)) {
      picked.push(candidate);
    }
  }

  return picked;
}

function orderStepsWithCooldownAwareness(
  steps: GeminiExecutionStep[],
  now: number
): GeminiExecutionStep[] {
  const healthy: GeminiExecutionStep[] = [];
  const cooledDown: GeminiExecutionStep[] = [];

  for (const step of steps) {
    if (isGeminiModelInCooldown(step.model, now)) {
      cooledDown.push(step);
    } else {
      healthy.push(step);
    }
  }

  cooledDown.sort((a, b) => {
    const infoA = getGeminiModelCooldownInfo(a.model, now);
    const infoB = getGeminiModelCooldownInfo(b.model, now);
    if (infoA.remainingMs !== infoB.remainingMs) {
      return infoA.remainingMs - infoB.remainingMs;
    }
    return getModelPriorityScore(b.model) - getModelPriorityScore(a.model);
  });

  return [...healthy, ...cooledDown];
}

export function buildGeminiExecutionPlan(params: {
  primaryApiKey: string;
  primaryMaskedKey?: string | null;
  primaryModel: string;
  fallbackModel?: string | null;
  backupApiKey?: string | null;
  backupMaskedKey?: string | null;
  detectedModels?: string[];
  now?: number;
}): GeminiExecutionStep[] {
  const now = params.now ?? Date.now();
  const primaryKey = String(params.primaryApiKey || '').trim();
  const primaryModel = normalizeGeminiModelId(params.primaryModel) || DEFAULT_GEMINI_SEARCH_MODEL;
  const fallbackModel = normalizeGeminiModelId(params.fallbackModel) || null;
  const backupKey = String(params.backupApiKey || '').trim() || null;
  const detectedModels = Array.isArray(params.detectedModels) ? params.detectedModels : [];

  const primarySteps: GeminiExecutionStep[] = [];

  if (primaryKey) {
    // Nível 1: Chave Principal + Modelo A
    primarySteps.push({
      apiKey: primaryKey,
      keySource: 'PRIMARY',
      model: primaryModel,
      planRole: 'PRIMARY',
      maskedKey: params.primaryMaskedKey || null,
    });

    // Nível 2: Chave Principal + Modelo B (Failover configurado)
    if (fallbackModel && fallbackModel !== primaryModel) {
      primarySteps.push({
        apiKey: primaryKey,
        keySource: 'PRIMARY',
        model: fallbackModel,
        planRole: 'FALLBACK_MODEL',
        maskedKey: params.primaryMaskedKey || null,
      });
    }

    // Nível 3: Chave Principal + até 3 variantes distintas com diversidade de família
    const level3Models = pickDiverseLevel3Candidates(
      primaryModel,
      fallbackModel,
      detectedModels,
      3,
      now
    );
    for (const model of level3Models) {
      primarySteps.push({
        apiKey: primaryKey,
        keySource: 'PRIMARY',
        model,
        planRole: 'FALLBACK_MODEL',
        maskedKey: params.primaryMaskedKey || null,
      });
    }
  }

  const backupSteps: GeminiExecutionStep[] = [];

  // Nível 4: Chave Espelho (Backup) + Modelo A -> Modelo B -> alternativa rápida saudável
  if (backupKey && backupKey !== primaryKey) {
    backupSteps.push({
      apiKey: backupKey,
      keySource: 'BACKUP',
      model: primaryModel,
      planRole: 'BACKUP_KEY',
      maskedKey: params.backupMaskedKey || null,
    });
    if (fallbackModel && fallbackModel !== primaryModel) {
      backupSteps.push({
        apiKey: backupKey,
        keySource: 'BACKUP',
        model: fallbackModel,
        planRole: 'BACKUP_KEY',
        maskedKey: params.backupMaskedKey || null,
      });
    }
    if (isGeminiModelInCooldown(primaryModel, now)) {
      const backupExtras = pickDiverseLevel3Candidates(
        primaryModel,
        fallbackModel,
        detectedModels,
        2,
        now
      );
      for (const m of backupExtras) {
        backupSteps.push({
          apiKey: backupKey,
          keySource: 'BACKUP',
          model: m,
          planRole: 'BACKUP_KEY',
          maskedKey: params.backupMaskedKey || null,
        });
      }
    }
  }

  const rawSteps = [
    ...orderStepsWithCooldownAwareness(primarySteps, now),
    ...orderStepsWithCooldownAwareness(backupSteps, now),
  ];

  const seen = new Set<string>();
  const deduped: GeminiExecutionStep[] = [];
  for (const step of rawSteps) {
    const sig = `${step.apiKey}::${step.model}`;
    if (seen.has(sig)) continue;
    seen.add(sig);
    deduped.push(step);
  }
  return deduped;
}

export async function executeGeminiPlanWithFailover<T>(params: {
  plan: GeminiExecutionStep[];
  executeStep: (step: GeminiExecutionStep, stepIndex: number) => Promise<T>;
  onFailoverDelayMs?: number;
}): Promise<{
  result: T;
  usedStep: GeminiExecutionStep;
  failoverUsed: boolean;
  failoverReason: string | null;
  attempts: GeminiAttemptSummary[];
  attemptedModels: string[];
}> {
  const {
    plan,
    executeStep,
    onFailoverDelayMs = process.env.NODE_ENV === 'test' ? 5 : 400,
  } = params;

  if (!Array.isArray(plan) || plan.length === 0) {
    throw new Error('Nenhum plano de execução Gemini disponível.');
  }

  const attempts: GeminiAttemptSummary[] = [];
  const attemptedModels: string[] = [];
  let firstFailReason: string | null = null;
  let lastError: any = null;

  for (let i = 0; i < plan.length; i++) {
    const step = plan[i];
    if (!attemptedModels.includes(step.model)) {
      attemptedModels.push(step.model);
    }

    try {
      const result = await executeStep(step, i);
      clearGeminiModelCooldown(step.model);
      attempts.push({
        planRole: step.planRole,
        keySource: step.keySource,
        model: step.model,
        success: true,
        httpStatus: 200,
      });
      if (i > 0 || step.planRole !== 'PRIMARY') {
        console.info(
          `[GEMINI_EXEC] resolved=200 model=${step.model} role=${step.planRole} key=${step.keySource} attempts=${attempts.length} failoverReason=${firstFailReason || 'NONE'} attempted=${JSON.stringify(attempts)}`
        );
      }
      return {
        result,
        usedStep: step,
        failoverUsed: i > 0 || step.planRole !== 'PRIMARY',
        failoverReason: i > 0 ? firstFailReason : null,
        attempts,
        attemptedModels,
      };
    } catch (err: any) {
      lastError = err;
      const failInfo = isGeminiFailoverableError(err);
      if (failInfo.reason === 'UNAVAILABLE' || failInfo.reason === 'TIMEOUT') {
        recordGeminiModelCooldown(step.model, failInfo.reason);
      }
      if (!firstFailReason && failInfo.reason) {
        firstFailReason = `${failInfo.reason} (${step.model})`;
      }
      const errorReason = failInfo.reason || String(err?.message || 'ERROR').slice(0, 140);
      attempts.push({
        planRole: step.planRole,
        keySource: step.keySource,
        model: step.model,
        success: false,
        httpStatus: failInfo.httpStatus,
        errorReason,
      });

      const hasNext = i < plan.length - 1;
      console.warn(
        `[GEMINI_FAILOVER] step=${i + 1}/${plan.length} role=${step.planRole} key=${step.keySource} model=${step.model} httpStatus=${failInfo.httpStatus ?? 'N/A'} reason=${errorReason} willRetry=${Boolean(failInfo.failover && hasNext)}`
      );
      if (!failInfo.failover || !hasNext) {
        break;
      }

      if (
        (failInfo.reason === 'RATE_LIMIT' || failInfo.reason === 'UNAVAILABLE') &&
        onFailoverDelayMs > 0
      ) {
        await new Promise((r) => setTimeout(r, onFailoverDelayMs));
      }
    }
  }

  console.error(
    `[GEMINI_FAILOVER_EXHAUSTED] attempts=${attempts.length} attemptedModels=${JSON.stringify(attemptedModels)} summary=${JSON.stringify(attempts)}`
  );

  const finalErr: any =
    lastError instanceof Error ? lastError : new Error(String(lastError || 'Falha Gemini'));
  finalErr.attemptedModels = attemptedModels;
  finalErr.attemptsSummary = attempts;
  finalErr.failoverReason = firstFailReason;
  finalErr.failoverUsed = attempts.length > 1;
  finalErr.httpStatus =
    attempts[attempts.length - 1]?.httpStatus ?? extractGeminiHttpStatus(finalErr) ?? 429;
  throw finalErr;
}
