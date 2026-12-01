import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import {
  clearCompanyCityScoutCache,
  setEventSearchAiClientOverrideForTests,
} from '../src/routes/events';
import eventsRoutes from '../src/routes/events';
import superadminRoutes from '../src/routes/superadmin';
import { setGeminiClientOverrideForTests } from '../src/services/geminiModelService';
import { setFreeWebSearchFetcherForTests } from '../src/services/freeWebSearchService';
import { addDaysToDateIso, formatDateBrt } from '../src/services/eventSearchConfigService';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa38_test_jwt_secret_11223344';
process.env.INTEGRATION_MASTER_KEY =
  process.env.INTEGRATION_MASTER_KEY ||
  'lumora_disposable_master_key_64hex_0123456789abcdef0123456789abcdef';
process.env.EXTERNAL_SERVICES_DISABLED = 'true';

const createdCompanyIds: string[] = [];
const createdUserIds: string[] = [];

function signToken(payload: {
  id: string;
  role: string;
  companyId?: string | null;
  name: string;
}) {
  return jwt.sign(payload, process.env.JWT_SECRET!, { expiresIn: '2h' });
}

function createTestApp() {
  const app = express();
  app.use(express.json());
  app.use('/api/events', eventsRoutes);
  app.use('/api/superadmin', superadminRoutes);
  return app;
}

async function withServer(
  run: (baseUrl: string) => Promise<void>
): Promise<void> {
  const app = createTestApp();
  const server = http.createServer(app);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address() as AddressInfo;
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    await run(baseUrl);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

async function seedCompanyAndUsers(suffix: string) {
  const hash = await bcrypt.hash('Test1234!', 6);
  const company = await prisma.company.create({
    data: {
      name: `Etapa38 Empresa ${suffix}`,
      tradeName: `Etapa38 ${suffix}`,
      cnpj: `${String(Math.floor(10000000000000 + Math.random() * 89999999999999)).slice(0, 14)}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
    },
  });
  createdCompanyIds.push(company.id);

  const superAdmin = await prisma.user.create({
    data: {
      name: `SuperAdmin E38 ${suffix}`,
      email: `super_e38_${suffix}_${randomUUID().slice(0, 6)}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      active: true,
    },
  });
  createdUserIds.push(superAdmin.id);

  const admin = await prisma.user.create({
    data: {
      name: `Admin E38 ${suffix}`,
      email: `admin_e38_${suffix}_${randomUUID().slice(0, 6)}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(admin.id);

  return {
    company,
    superAdminToken: signToken({
      id: superAdmin.id,
      role: 'SUPER_ADMIN',
      companyId: null,
      name: superAdmin.name,
    }),
    adminToken: signToken({
      id: admin.id,
      role: 'ADMIN',
      companyId: company.id,
      name: admin.name,
    }),
  };
}

after(async () => {
  setEventSearchAiClientOverrideForTests(null);
  setGeminiClientOverrideForTests(null);
  setFreeWebSearchFetcherForTests(null);

  if (createdCompanyIds.length > 0) {
    for (const cid of createdCompanyIds) {
      clearCompanyCityScoutCache(cid);
      await prisma.stateRadarCache.deleteMany({
        where: { state: { contains: `:${cid}:` } },
      });
    }
    await prisma.apiUsageLog.deleteMany({
      where: { companyId: { in: createdCompanyIds } },
    });
    await prisma.apiUsageRecord.deleteMany({
      where: { companyId: { in: createdCompanyIds } },
    });
    await prisma.companyIntegration.deleteMany({
      where: { companyId: { in: createdCompanyIds } },
    });
    await prisma.companyEventSearchConfig.deleteMany({
      where: { companyId: { in: createdCompanyIds } },
    });
    await prisma.operationalAuditEvent.deleteMany({
      where: { companyId: { in: createdCompanyIds } },
    });
    await prisma.company.deleteMany({
      where: { id: { in: createdCompanyIds } },
    });
  }
  if (createdUserIds.length > 0) {
    await prisma.user.deleteMany({
      where: { id: { in: createdUserIds } },
    });
  }
  await disconnectPrisma();
});

test('1. Motor Híbrido Gratuito (Google/Bing News RSS BR) + Gemini 1 Passo sem Google Search Grounding', async () => {
  const { company, superAdminToken, adminToken } = await seedCompanyAndUsers('hybrid');
  const todayBrt = formatDateBrt();
  const pastEnd = addDaysToDateIso(todayBrt, -5);
  const ev1Start = addDaysToDateIso(todayBrt, 12);
  const ev1End = addDaysToDateIso(ev1Start, 6);
  const ev2Start = addDaysToDateIso(todayBrt, 25);
  const ev2End = addDaysToDateIso(ev2Start, 6);

  const fetchedFeedUrls: string[] = [];
  setFreeWebSearchFetcherForTests(async ({ url }) => {
    fetchedFeedUrls.push(url);
    if (url.includes('news.google.com')) {
      return `<?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel>
          <item>
            <title>Expo Goiânia ${ev1Start.slice(0, 4)} confirma shows e rodeio - G1 Goiás</title>
            <link>https://g1.globo.com/go/goias/noticia/expo-goiania.ghtml</link>
            <pubDate>Tue, 10 Nov 2026 12:00:00 GMT</pubDate>
            <description>Grande feira agropecuária em Goiânia entre ${ev1Start} e ${ev1End}.</description>
            <source url="https://g1.globo.com">G1 Goiás</source>
          </item>
          <item>
            <title>Festival Gastronômico de Goiânia atrai 25 mil pessoas - O Popular</title>
            <link>https://opopular.com.br/festival-goiania-eventos</link>
            <pubDate>Wed, 11 Nov 2026 10:00:00 GMT</pubDate>
            <description>Evento cultural confirmado para ${ev2Start} até ${ev2End}.</description>
            <source url="https://opopular.com.br">O Popular</source>
          </item>
        </channel></rss>`;
    }
    return `<?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0"><channel>
        <item>
          <title>Agenda cultural de Goiânia traz rodeio antigo</title>
          <link>https://agenda.goiania.br/antigo</link>
          <description>Edição passada de ${pastEnd}.</description>
          <source>Agenda Goiânia</source>
        </item>
      </channel></rss>`;
  });

  const recordedGeminiCalls: any[] = [];
  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      generateContent: async (req: any) => {
        recordedGeminiCalls.push(req);
        return {
          text: JSON.stringify({
            cityInfo: {
              name: 'Goiânia',
              state: 'GO',
              summary: 'Capital de Goiás com forte calendário agropecuário e cultural.',
              population: '1.437.366 habitantes',
              perCapitaIncome: 'R$ 42.100/ano',
              gdp: 'R$ 59,8 bilhões',
              economicActivities: 'Serviços, agronegócio e eventos',
              principaisFestasFixas: 'Pecuária de Goiânia e Festival Cultural',
              cityAge: '93 anos',
            },
            events: [
              {
                name: 'Expo Goiânia',
                category: 'Exposição Agropecuária',
                city: 'Goiânia - GO',
                state: 'GO',
                location: 'Parque de Exposições de Goiânia',
                startDate: ev1Start,
                endDate: ev1End,
                estimatedAudience: '30.000 pessoas',
                ticketPrice: 'R$ 60,00',
                entryType: 'PAID',
                organizer: 'Sindicato Rural',
                organizerContact: '(62) 99999-1111',
                socialMedia: '@expogoiania',
                sourceIndex: 1,
                sourceUrl: 'https://g1.globo.com/go/goias/noticia/expo-goiania.ghtml',
                sourcePlatform: 'G1 Goiás',
                score: 'HIGH',
                notes: 'Grande potencial para cobertura fotográfica',
              },
              {
                name: 'Festival Gastronômico de Goiânia',
                category: 'Festival Cultural',
                city: 'Goiânia - GO',
                state: 'GO',
                location: 'Centro Cultural Oscar Niemeyer',
                startDate: ev2Start,
                endDate: ev2End,
                estimatedAudience: '25.000 pessoas',
                ticketPrice: 'Entrada Franca',
                entryType: 'FREE',
                organizer: 'Secult GO',
                organizerContact: '(62) 98888-2222',
                socialMedia: '@festgoiania',
                sourceIndex: 2,
                sourceUrl: 'https://opopular.com.br/festival-goiania-eventos',
                sourcePlatform: 'O Popular',
                score: 'HIGH',
                notes: 'Público familiar e alto movimento',
              },
              {
                name: 'Rodeio Passado Expirado',
                category: 'Rodeio',
                city: 'Goiânia - GO',
                state: 'GO',
                location: 'Parque Antigo',
                startDate: addDaysToDateIso(pastEnd, -2),
                endDate: pastEnd,
                estimatedAudience: '10.000 pessoas',
                sourceIndex: 3,
                sourceUrl: 'https://agenda.goiania.br/antigo',
                score: 'MEDIUM',
              },
            ],
          }),
          usageMetadata: {
            promptTokenCount: 320,
            candidatesTokenCount: 180,
            totalTokens: 500,
          },
        };
      },
    },
  }));

  try {
    await withServer(async (baseUrl) => {
      const saveResp = await fetch(
        `${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`,
        {
          method: 'PUT',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${superAdminToken}`,
          },
          body: JSON.stringify({
            apiKey: 'AIzaTestHybridPrimaryKey_123456',
            geminiModel: 'gemini-3-flash-preview',
          }),
        }
      );
      assert.equal(saveResp.status, 200);

      // Ajustar minDurationDays para 2 para testar filtro normal
      clearCompanyCityScoutCache(company.id);

      const searchResp = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Goiânia', force: true }),
      });

      assert.equal(searchResp.status, 200);
      const data: any = await searchResp.json();

      // Garante coleta RSS gratuita em Google News + Bing News e apenas 1 chamada Gemini SEM googleSearch tool
      assert.ok(fetchedFeedUrls.some((u) => u.includes('news.google.com/rss/search')));
      assert.ok(fetchedFeedUrls.some((u) => u.includes('bing.com/news/search')));
      assert.equal(recordedGeminiCalls.length, 1);
      assert.equal(recordedGeminiCalls[0].config?.tools, undefined);
      assert.equal(data.searchMeta?.searchEngine, 'FREE_RSS_HYBRID');
      assert.equal(data.searchMeta?.usedModel, 'gemini-3-flash-preview');
      assert.equal(data.searchMeta?.failoverUsed, false);
      assert.ok((data.searchMeta?.webSourcesCount || 0) >= 2);
      // Evento passado foi descartado pelo filtro determinístico
      assert.equal(data.events.length, 2);
      assert.ok(
        data.events.every((e: any) => e.verificationStatus === 'VERIFIED_SOURCE'),
        'Todos os eventos do RSS devem sair como VERIFIED_SOURCE'
      );

      // Radar Estadual também usa FREE_RSS_HYBRID em 1 chamada
      const radarResp = await fetch(
        `${baseUrl}/api/events/state-radar?state=GO&force=true`,
        { headers: { Authorization: `Bearer ${adminToken}` } }
      );
      assert.equal(radarResp.status, 200);
      const radarData: any = await radarResp.json();
      assert.equal(recordedGeminiCalls.length, 2);
      assert.equal(radarData.searchMeta?.searchEngine, 'FREE_RSS_HYBRID');
      assert.equal(radarData.events.length, 2);

      // Exatamente 1 log consolidado por requisição HTTP (1 search + 1 radar = 2)
      const usageLogs = await prisma.apiUsageLog.findMany({
        where: { companyId: company.id },
      });
      assert.equal(usageLogs.length, 2);
      assert.equal(usageLogs[0].totalTokens, 500);
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('2. Failover Nível 2: 429 RESOURCE_EXHAUSTED no Plano A alterna automaticamente para Plano B e registra telemetria', async () => {
  const { company, superAdminToken, adminToken } = await seedCompanyAndUsers('failover-b');
  const todayBrt = formatDateBrt();
  const ev1Start = addDaysToDateIso(todayBrt, 10);
  const ev1End = addDaysToDateIso(ev1Start, 6);
  const ev2Start = addDaysToDateIso(todayBrt, 20);
  const ev2End = addDaysToDateIso(ev2Start, 6);

  setFreeWebSearchFetcherForTests(async () => `<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <item><title>Feira Agro ${ev1Start.slice(0, 4)}</title><link>https://g1.globo.com/go/feira</link><description>${ev1Start}</description></item>
      <item><title>Festival Música ${ev2Start.slice(0, 4)}</title><link>https://opopular.com.br/festival</link><description>${ev2Start}</description></item>
    </channel></rss>`);

  const modelsCalled: string[] = [];
  const mockFactory = () => ({
    models: {
      list: async () => ({
        models: [
          { name: 'models/gemini-3-flash-preview', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-2.5-flash', supportedGenerationMethods: ['generateContent'] },
        ],
      }),
      generateContent: async (req: any) => {
        modelsCalled.push(req.model);
        if (req.model === 'gemini-3-flash-preview') {
          const err: any = new Error('RESOURCE_EXHAUSTED: quota exceeded for gemini-3-flash-preview');
          err.status = 429;
          throw err;
        }
        return {
          text: JSON.stringify({
            cityInfo: { name: 'Anápolis', state: 'GO', summary: 'Polo industrial.' },
            events: [
              {
                name: 'Feira Agro Anápolis',
                category: 'Feira',
                city: 'Anápolis - GO',
                state: 'GO',
                startDate: ev1Start,
                endDate: ev1End,
                sourceIndex: 1,
                sourceUrl: 'https://g1.globo.com/go/feira',
              },
              {
                name: 'Festival Música Anápolis',
                category: 'Festival',
                city: 'Anápolis - GO',
                state: 'GO',
                startDate: ev2Start,
                endDate: ev2End,
                sourceIndex: 2,
                sourceUrl: 'https://opopular.com.br/festival',
              },
            ],
          }),
          usageMetadata: { promptTokenCount: 150, candidatesTokenCount: 90, totalTokens: 240 },
        };
      },
    },
  });

  setGeminiClientOverrideForTests(mockFactory);
  setEventSearchAiClientOverrideForTests(mockFactory);

  try {
    await withServer(async (baseUrl) => {
      await fetch(`${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`, {
        method: 'PUT',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${superAdminToken}`,
        },
        body: JSON.stringify({
          apiKey: 'AIzaTestFailoverPrimary_987654',
          geminiModel: 'gemini-3-flash-preview',
          geminiFallbackModel: 'gemini-2.5-flash',
        }),
      });

      const testResp = await fetch(
        `${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini/test`,
        {
          method: 'POST',
          headers: { Authorization: `Bearer ${superAdminToken}` },
        }
      );
      assert.equal(testResp.status, 200);
      const testData: any = await testResp.json();
      assert.equal(testData.success, true);
      assert.equal(testData.activeModel, 'gemini-2.5-flash');
      assert.equal(testData.usedFailover, true);

      // Re-salva Plano A = gemini-3-flash-preview para validar failover no runtime da busca também
      await fetch(`${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`, {
        method: 'PUT',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${superAdminToken}`,
        },
        body: JSON.stringify({
          geminiModel: 'gemini-3-flash-preview',
          geminiFallbackModel: 'gemini-2.5-flash',
        }),
      });
      modelsCalled.length = 0;

      const searchResp = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Anápolis', force: true }),
      });
      assert.equal(searchResp.status, 200);
      const data: any = await searchResp.json();
      assert.deepEqual(modelsCalled.slice(0, 2), [
        'gemini-3-flash-preview',
        'gemini-2.5-flash',
      ]);
      assert.equal(data.searchMeta?.usedModel, 'gemini-2.5-flash');
      assert.equal(data.searchMeta?.usedPlan, 'FALLBACK_MODEL');
      assert.equal(data.searchMeta?.failoverUsed, true);
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setGeminiClientOverrideForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('3. Failover Nível 4 (Chave Espelho criptografada no cofre, mascaramento, ativação em 503 e atualização parcial)', async () => {
  const { company, superAdminToken, adminToken } = await seedCompanyAndUsers('backup-key');
  const PRIMARY_KEY = 'AIzaPrimaryKeyExhausted_11111111';
  const BACKUP_KEY = 'AIzaMirrorBackupSecret_99999999';

  const todayBrt = formatDateBrt();
  const evStart = addDaysToDateIso(todayBrt, 14);
  const evEnd = addDaysToDateIso(evStart, 6);

  setFreeWebSearchFetcherForTests(async () => `<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <item><title>Expo Backup GO</title><link>https://g1.globo.com/go/backup</link><description>${evStart}</description></item>
      <item><title>Feira Espelho GO</title><link>https://opopular.com.br/espelho</link><description>${evStart}</description></item>
    </channel></rss>`);

  const invokedPairs: string[] = [];
  setEventSearchAiClientOverrideForTests((apiKey: string) => ({
    models: {
      generateContent: async (req: any) => {
        invokedPairs.push(`${apiKey}::${req.model}`);
        if (apiKey === PRIMARY_KEY) {
          const err: any = new Error('UNAVAILABLE: Primary key overloaded (503)');
          err.status = 503;
          throw err;
        }
        return {
          text: JSON.stringify({
            events: [
              {
                name: 'Expo Backup GO',
                category: 'Exposição',
                city: 'Rio Verde - GO',
                state: 'GO',
                startDate: evStart,
                endDate: evEnd,
                sourceIndex: 1,
                sourceUrl: 'https://g1.globo.com/go/backup',
              },
              {
                name: 'Feira Espelho GO',
                category: 'Feira',
                city: 'Jataí - GO',
                state: 'GO',
                startDate: evStart,
                endDate: evEnd,
                sourceIndex: 2,
                sourceUrl: 'https://opopular.com.br/espelho',
              },
            ],
          }),
          usageMetadata: { promptTokenCount: 100, candidatesTokenCount: 80, totalTokens: 180 },
        };
      },
    },
  }));

  try {
    await withServer(async (baseUrl) => {
      const saveResp = await fetch(
        `${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`,
        {
          method: 'PUT',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${superAdminToken}`,
          },
          body: JSON.stringify({
            apiKey: PRIMARY_KEY,
            geminiModel: 'gemini-3-flash-preview',
            geminiFallbackModel: 'gemini-2.5-flash',
            fallbackApiKey: BACKUP_KEY,
          }),
        }
      );
      assert.equal(saveResp.status, 200);
      const saveBody: any = await saveResp.json();
      assert.equal(saveBody.hasFallbackKey, true);
      assert.equal(saveBody.fallbackMaskedKey, '••••9999');

      // Verifica criptografia no banco (nunca texto puro)
      const integ = await prisma.companyIntegration.findUnique({
        where: {
          companyId_category_environment: {
            companyId: company.id,
            category: 'AI_RESEARCH',
            environment: 'PRODUCTION',
          },
        },
      });
      const serialized = JSON.stringify(integ?.configMetadata || {});
      assert.ok(serialized.includes('encryptedFallbackApiKey'));
      assert.ok(!serialized.includes(BACKUP_KEY), 'Chave Espelho NÃO pode ficar em texto puro');

      // Busca aciona Plano A -> Plano B -> Alt Flash na Primária (todos 503) -> Chave Espelho
      const radarResp = await fetch(
        `${baseUrl}/api/events/state-radar?state=GO&force=true`,
        { headers: { Authorization: `Bearer ${adminToken}` } }
      );
      assert.equal(radarResp.status, 200);
      const radarData: any = await radarResp.json();
      assert.equal(radarData.searchMeta?.usedPlan, 'BACKUP_KEY');
      assert.equal(radarData.searchMeta?.failoverUsed, true);
      assert.ok(invokedPairs.some((p) => p.startsWith(`${BACKUP_KEY}::`)));

      // Atualização parcial de Plano B preserva Chave Espelho intacta
      const patchResp = await fetch(
        `${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`,
        {
          method: 'PUT',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${superAdminToken}`,
          },
          body: JSON.stringify({
            geminiFallbackModel: 'gemini-2.5-flash-lite',
          }),
        }
      );
      assert.equal(patchResp.status, 200);
      const patchBody: any = await patchResp.json();
      assert.equal(patchBody.geminiFallbackModel, 'gemini-2.5-flash-lite');
      assert.equal(patchBody.hasFallbackKey, true);
      assert.equal(patchBody.fallbackMaskedKey, '••••9999');

      // Remoção explícita da Chave Espelho mantém chave principal intacta
      const clearResp = await fetch(
        `${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`,
        {
          method: 'PUT',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${superAdminToken}`,
          },
          body: JSON.stringify({ clearFallbackKey: true }),
        }
      );
      assert.equal(clearResp.status, 200);
      const clearBody: any = await clearResp.json();
      assert.equal(clearBody.configured, true);
      assert.equal(clearBody.hasFallbackKey, false);
      assert.equal(clearBody.fallbackMaskedKey, null);
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('4. Auditoria Radar: diferença entre GEMINI_PROVIDER_RATE_LIMIT (429 externo sem vazar cota) vs COMPANY_INTERNAL_QUOTA_EXCEEDED + resiliência quando Grounding falha', async () => {
  const { company, superAdminToken, adminToken } = await seedCompanyAndUsers('quota-diff');
  const todayBrt = formatDateBrt();
  const evStart = addDaysToDateIso(todayBrt, 9);
  const evEnd = addDaysToDateIso(evStart, 6);

  setFreeWebSearchFetcherForTests(async () => `<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <item><title>Evento Único RSS GO</title><link>https://g1.globo.com/go/unico</link><description>${evStart}</description></item>
    </channel></rss>`);

  let mode: 'ALL_429' | 'HYBRID_OK_GROUNDING_429' = 'ALL_429';
  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      generateContent: async (req: any) => {
        if (mode === 'ALL_429') {
          const err: any = new Error('RESOURCE_EXHAUSTED: 429');
          err.status = 429;
          throw err;
        }
        // Em HYBRID_OK_GROUNDING_429: extração do RSS (sem tools) funciona com 1 evento válido,
        // e o complemento Grounding (< 2 eventos) falha com 429 — requisição NÃO deve quebrar!
        if (Array.isArray(req.config?.tools) && req.config.tools.length > 0) {
          const err: any = new Error('RESOURCE_EXHAUSTED: grounding 429');
          err.status = 429;
          throw err;
        }
        return {
          text: JSON.stringify({
            events: [
              {
                name: 'Evento Único RSS GO',
                category: 'Feira Regional',
                city: 'Catalão - GO',
                state: 'GO',
                startDate: evStart,
                endDate: evEnd,
                sourceIndex: 1,
                sourceUrl: 'https://g1.globo.com/go/unico',
              },
            ],
          }),
          usageMetadata: { promptTokenCount: 90, candidatesTokenCount: 50, totalTokens: 140 },
        };
      },
    },
  }));

  try {
    await withServer(async (baseUrl) => {
      await fetch(`${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`, {
        method: 'PUT',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${superAdminToken}`,
        },
        body: JSON.stringify({
          apiKey: 'AIzaTestQuotaAuditKey_555555',
          geminiModel: 'gemini-3-flash-preview',
          geminiFallbackModel: 'gemini-2.5-flash',
        }),
      });

      // Define cota mensal interna = 1 unidade para a empresa
      await prisma.companyIntegration.update({
        where: {
          companyId_category_environment: {
            companyId: company.id,
            category: 'AI_RESEARCH',
            environment: 'PRODUCTION',
          },
        },
        data: { monthlyUnitsLimit: 1 },
      });

      // 4a. Provedor Google retorna 429 -> resposta deve ser GEMINI_PROVIDER_RATE_LIMIT e reserva DEVE ser liberada
      mode = 'ALL_429';
      const extLimitResp = await fetch(
        `${baseUrl}/api/events/state-radar?state=GO&force=true`,
        { headers: { Authorization: `Bearer ${adminToken}` } }
      );
      assert.equal(extLimitResp.status, 429);
      const extLimitBody: any = await extLimitResp.json();
      assert.equal(extLimitBody.errorCode, 'GEMINI_PROVIDER_RATE_LIMIT');
      assert.ok(Array.isArray(extLimitBody.attemptedModels));
      assert.ok(extLimitBody.attemptedModels.length >= 2);

      // Reserva deve ter sido RELEASED (não PENDING_CONFIRMATION) -> uso mensal continua 0
      const pendingOrConfirmed = await prisma.apiUsageRecord.count({
        where: {
          companyId: company.id,
          status: { in: ['RESERVED', 'PENDING_CONFIRMATION', 'SUCCESS'] },
        },
      });
      assert.equal(pendingOrConfirmed, 0, 'Erro 429 externo NÃO pode consumir nem reter cota interna');

      // 4b. Agora com 1 evento válido no RSS e Grounding falhando em 429 -> NÃO deve falhar e devolve HTTP 200
      mode = 'HYBRID_OK_GROUNDING_429';
      const partialOkResp = await fetch(
        `${baseUrl}/api/events/state-radar?state=GO&force=true`,
        { headers: { Authorization: `Bearer ${adminToken}` } }
      );
      assert.equal(partialOkResp.status, 200);
      const partialOkBody: any = await partialOkResp.json();
      assert.equal(partialOkBody.events.length, 1);
      assert.equal(partialOkBody.searchMeta?.searchEngine, 'FREE_RSS_HYBRID');

      // 4c. Agora a cota mensal interna = 1 foi legitimamente consumida -> próxima chamada retorna COMPANY_INTERNAL_QUOTA_EXCEEDED
      const intLimitResp = await fetch(
        `${baseUrl}/api/events/state-radar?state=MT&force=true`,
        { headers: { Authorization: `Bearer ${adminToken}` } }
      );
      assert.equal(intLimitResp.status, 429);
      const intLimitBody: any = await intLimitResp.json();
      assert.equal(intLimitBody.errorCode, 'COMPANY_INTERNAL_QUOTA_EXCEEDED');
      assert.equal(intLimitBody.limitType, 'UNITS');
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('5. Segurança Fail-Closed: empresa sem chave Gemini recebe HTTP 403 COMPANY_GEMINI_KEY_REQUIRED mesmo no Radar/Híbrido', async () => {
  const { adminToken } = await seedCompanyAndUsers('no-key');
  await withServer(async (baseUrl) => {
    const searchResp = await fetch(`${baseUrl}/api/events/search?force=true`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${adminToken}`,
      },
      body: JSON.stringify({ city: 'Goiânia', force: true }),
    });
    assert.equal(searchResp.status, 403);
    const body1: any = await searchResp.json();
    assert.equal(body1.code, 'COMPANY_GEMINI_KEY_REQUIRED');

    const radarResp = await fetch(`${baseUrl}/api/events/state-radar?state=GO&force=true`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(radarResp.status, 403);
    const body2: any = await radarResp.json();
    assert.equal(body2.code, 'COMPANY_GEMINI_KEY_REQUIRED');
  });
});
