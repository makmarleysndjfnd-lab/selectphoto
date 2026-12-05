import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import eventsRoutes, {
  clearCompanyCityScoutCache,
  setEventSearchAiClientOverrideForTests,
} from '../src/routes/events';
import superadminRoutes from '../src/routes/superadmin';
import {
  DEFAULT_GEMINI_SEARCH_MODEL,
  GEMINI_FALLBACK_CANDIDATES,
  clearGeminiModelCooldowns,
  getModelPriorityScore,
  isGeminiModelInCooldown,
} from '../src/services/geminiModelService';
import {
  buildFreeWebSearchQueries,
  searchEventsWebFree,
  setFreeWebSearchFetcherForTests,
} from '../src/services/freeWebSearchService';
import {
  DEFAULT_EVENT_SEARCH_CONFIG,
  addDaysToDateIso,
  formatDateBrt,
} from '../src/services/eventSearchConfigService';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa48_test_jwt_secret_11223344';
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

async function withServer<T>(run: (baseUrl: string) => Promise<T>): Promise<T> {
  const app = createTestApp();
  const server = http.createServer(app);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address() as AddressInfo;
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    return await run(baseUrl);
  } finally {
    server.closeAllConnections();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

async function seedCompanyAndUsers(suffix: string) {
  const hash = await bcrypt.hash('Test48!', 6);
  const company = await prisma.company.create({
    data: {
      name: `Etapa48 Empresa ${suffix}`,
      tradeName: `Etapa48 ${suffix}`,
      cnpj: `${Math.floor(10000000000000 + Math.random() * 89999999999999)}`.slice(0, 14),
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
    },
  });
  createdCompanyIds.push(company.id);

  const adminUser = await prisma.user.create({
    data: {
      name: `Admin E48 ${suffix}`,
      email: `admin_e48_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(adminUser.id);

  const saUser = await prisma.user.create({
    data: {
      name: `SuperAdmin E48 ${suffix}`,
      email: `sa_e48_${suffix}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      companyId: null,
      active: true,
    },
  });
  createdUserIds.push(saUser.id);

  return {
    company,
    adminToken: signToken({
      id: adminUser.id,
      role: 'ADMIN',
      companyId: company.id,
      name: adminUser.name,
    }),
    superAdminToken: signToken({
      id: saUser.id,
      role: 'SUPER_ADMIN',
      companyId: null,
      name: saUser.name,
    }),
  };
}

after(async () => {
  setFreeWebSearchFetcherForTests(null);
  setEventSearchAiClientOverrideForTests(null);
  clearGeminiModelCooldowns();
  for (const companyId of createdCompanyIds) {
    clearCompanyCityScoutCache(companyId);
    await prisma.apiUsageLog.deleteMany({ where: { companyId } }).catch(() => {});
    await (prisma as any).apiUsageReservation?.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.companyEventSearchConfig.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.companyIntegration.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.user.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.company.delete({ where: { id: companyId } }).catch(() => {});
  }
  if (createdUserIds.length > 0) {
    await prisma.user.deleteMany({ where: { id: { in: createdUserIds } } }).catch(() => {});
  }
  await disconnectPrisma();
});

test('1. Ranking prioriza GA (gemini-2.5-flash > 2.5-flash-lite > 2.0-flash > preview) e remove modelos inexistentes de GEMINI_FALLBACK_CANDIDATES', () => {
  assert.equal(DEFAULT_GEMINI_SEARCH_MODEL, 'gemini-2.5-flash');
  assert.deepEqual(GEMINI_FALLBACK_CANDIDATES, [
    'gemini-2.5-flash',
    'gemini-2.5-flash-lite',
    'gemini-2.0-flash',
    'gemini-2.0-flash-lite',
  ]);
  assert.ok(!GEMINI_FALLBACK_CANDIDATES.includes('gemini-3.5-flash-lite'));
  assert.ok(!GEMINI_FALLBACK_CANDIDATES.includes('gemini-3.0-flash'));
  assert.ok(!GEMINI_FALLBACK_CANDIDATES.includes('gemini-3-flash-preview'));

  assert.ok(
    getModelPriorityScore('gemini-2.5-flash') > getModelPriorityScore('gemini-2.5-flash-lite')
  );
  assert.ok(
    getModelPriorityScore('gemini-2.5-flash-lite') > getModelPriorityScore('gemini-2.0-flash')
  );
  assert.ok(
    getModelPriorityScore('gemini-2.0-flash') > getModelPriorityScore('gemini-3-flash-preview')
  );
});

test('2. Duas buscas consecutivas (Goiânia -> Sinop/MT) com 503 no 1º modelo concluem com HTTP 200 via failover sem vazar 503', async () => {
  clearGeminiModelCooldowns();
  const suffix = randomUUID().slice(0, 8);
  const { company, adminToken, superAdminToken } = await seedCompanyAndUsers(suffix);

  const todayBrt = formatDateBrt(new Date());
  const ev1Start = addDaysToDateIso(todayBrt, 20);
  const ev1End = addDaysToDateIso(todayBrt, 22);
  const ev2Start = addDaysToDateIso(todayBrt, 45);
  const ev2End = addDaysToDateIso(todayBrt, 47);

  setFreeWebSearchFetcherForTests(async ({ query }) => {
    const cityLabel = query.includes('Sinop') ? 'Sinop' : 'Goiânia';
    return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>Exposição e Rodeio de ${cityLabel} confirma programação oficial</title>
    <link>https://news.google.com/rss/articles/${cityLabel.toLowerCase()}-expo</link>
    <pubDate>${new Date().toUTCString()}</pubDate>
    <source url="https://portal.local">Portal Regional</source>
    <description>Evento confirmado em ${cityLabel}.</description>
  </item>
</channel></rss>`;
  });

  const calledModels: string[] = [];
  let searchNumber = 0;

  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      list: async () => ({
        models: [
          { name: 'models/gemini-3-flash-preview', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-2.5-flash', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-2.5-flash-lite', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-2.0-flash', supportedGenerationMethods: ['generateContent'] },
        ],
      }),
      generateContent: async (req: any) => {
        calledModels.push(req.model);
        // 1ª busca: Plano A (gemini-3-flash-preview) e 2.5-flash retornam 503 -> conclui em 2.5-flash-lite
        if (searchNumber === 1 && (req.model === 'gemini-3-flash-preview' || req.model === 'gemini-2.5-flash')) {
          const err: any = new Error('UNAVAILABLE: model overloaded (503)');
          err.status = 503;
          throw err;
        }
        // 2ª busca: 2.5-flash-lite (promovido/Plano B) também retorna 503 -> conclui em 2.0-flash sem vazar 503!
        if (searchNumber === 2 && req.model !== 'gemini-2.0-flash') {
          const err: any = new Error('This model is currently experiencing high demand.');
          err.status = 503;
          throw err;
        }

        const isMt = searchNumber === 2;
        return {
          text: JSON.stringify({
            cityInfo: {
              name: isMt ? 'Sinop' : 'Goiânia',
              state: isMt ? 'MT' : 'GO',
              summary: 'Polo comercial regional.',
            },
            events: [
              {
                name: isMt ? 'Exponop Sinop' : 'Pecuária de Goiânia',
                category: 'Exposição Agropecuária',
                city: isMt ? 'Sinop - MT' : 'Goiânia - GO',
                state: isMt ? 'MT' : 'GO',
                startDate: isMt ? ev2Start : ev1Start,
                endDate: isMt ? ev2End : ev1End,
                sourceIndex: 1,
                sourceUrl: isMt
                  ? 'https://news.google.com/rss/articles/sinop-expo'
                  : 'https://news.google.com/rss/articles/goiânia-expo',
              },
            ],
          }),
          usageMetadata: { promptTokenCount: 95, candidatesTokenCount: 55, totalTokens: 150 },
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
            apiKey: 'AIzaTestE48Resilience_9988',
            geminiModel: 'gemini-3-flash-preview',
          }),
        }
      );
      assert.equal(saveResp.status, 200);

      // Busca 1: Goiânia - GO
      searchNumber = 1;
      const resp1 = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Goiânia - GO', force: true }),
      });
      assert.equal(resp1.status, 200);
      const body1: any = await resp1.json();
      assert.equal(body1.searchMeta?.usedModel, 'gemini-2.5-flash-lite');
      assert.equal(body1.searchMeta?.failoverUsed, true);
      assert.equal(isGeminiModelInCooldown('gemini-3-flash-preview'), true);
      assert.equal(isGeminiModelInCooldown('gemini-2.5-flash'), true);

      // Busca 2 consecutiva: Sinop - MT
      searchNumber = 2;
      const resp2 = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Sinop - MT', force: true }),
      });
      assert.equal(resp2.status, 200);
      const body2: any = await resp2.json();
      assert.equal(body2.searchMeta?.usedModel, 'gemini-2.0-flash');
      assert.equal(body2.events?.length, 1);
      assert.ok(calledModels.includes('gemini-2.0-flash'));
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('3. Busca de 380 dias cobre ano atual e próximo ano, preserva itens futuros válidos no horizonte e bloqueia alucinação sem URL real', async () => {
  clearGeminiModelCooldowns();
  const refDate = new Date('2026-12-04T15:00:00Z'); // 12:00 BRT de 2026-12-04
  const cfg380 = {
    ...DEFAULT_EVENT_SEARCH_CONFIG,
    horizonDays: 380,
  };

  // 3a. Queries cobrem 2026 e 2027, incluem termos de calendário/programação e não juntam múltiplos site:
  const queries = buildFreeWebSearchQueries({
    mode: 'CITY',
    city: 'Goiânia - GO',
    config: cfg380,
    referenceDate: refDate,
  });

  assert.ok(queries.length >= 5);
  assert.ok(
    queries.every((q) => !q.includes('"Goiânia - GO"')),
    'Não deve exigir hífen literal "Goiânia - GO" dentro de aspas'
  );
  assert.ok(
    queries.some((q) => q.includes('2026') && q.includes('2027')),
    'Deve cobrir ano atual (2026) e próximo ano (2027)'
  );
  assert.ok(
    queries.some((q) => q.includes('2027') && q.includes('calendário') && q.includes('programação')),
    'Deve gerar query explícita de calendário/programação para o próximo ano'
  );
  for (const q of queries) {
    const siteCount = (q.match(/\bsite:/g) || []).length;
    assert.ok(siteCount <= 1, `Query não deve combinar múltiplos operadores site: (${q})`);
  }

  // 3b. searchEventsWebFree com horizonDays=380 preserva itens futuros válidos (ex.: +180d e +320d) e descarta > 380d (+420d)
  const validFuture180 = new Date(refDate.getTime() + 180 * 86400_000).toUTCString();
  const validFuture320 = new Date(refDate.getTime() + 320 * 86400_000).toUTCString();
  const beyondHorizon420 = new Date(refDate.getTime() + 420 * 86400_000).toUTCString();

  setFreeWebSearchFetcherForTests(async ({ provider, query }) => {
    if (provider === 'BING_NEWS_RSS') return '<rss><channel></channel></rss>';
    if (query.includes('calendário') && query.includes('2027')) {
      return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>Pecuária de Goiânia 2027 confirma programação de rodeio e shows</title>
    <link>https://www.goiania.go.gov.br/eventos/pecuaria-2027</link>
    <pubDate>${validFuture180}</pubDate>
    <source url="https://www.goiania.go.gov.br">Prefeitura de Goiânia</source>
  </item>
  <item>
    <title>Aniversário de Goiânia 2027 terá festival e parque</title>
    <link>https://www.goiania.go.gov.br/eventos/aniversario-2027</link>
    <pubDate>${validFuture320}</pubDate>
    <source url="https://www.goiania.go.gov.br">Prefeitura de Goiânia</source>
  </item>
  <item>
    <title>Evento fora da janela de 380 dias em 2028</title>
    <link>https://www.goiania.go.gov.br/eventos/fora-janela-2028</link>
    <pubDate>${beyondHorizon420}</pubDate>
    <source url="https://www.goiania.go.gov.br">Prefeitura de Goiânia</source>
  </item>
</channel></rss>`;
    }
    return '<rss><channel></channel></rss>';
  });

  const webOut = await searchEventsWebFree({
    mode: 'CITY',
    city: 'Goiânia - GO',
    config: cfg380,
    referenceDate: refDate,
  });

  assert.equal(webOut.items.length, 2, 'Deve manter itens futuros de +180d e +320d e descartar +420d');
  assert.ok(webOut.items.some((i) => i.title.includes('Pecuária de Goiânia 2027')));
  assert.ok(webOut.items.some((i) => i.title.includes('Aniversário de Goiânia 2027')));

  // 3c. Pipeline E2E em /api/events/search mantém eventos com URL real e rejeita URL alucinada
  const suffix = randomUUID().slice(0, 8);
  const { company, adminToken, superAdminToken } = await seedCompanyAndUsers(suffix);
  const todayBrt = formatDateBrt(new Date());
  const d1Start = addDaysToDateIso(todayBrt, 120);
  const d1End = addDaysToDateIso(todayBrt, 125);
  const d2Start = addDaysToDateIso(todayBrt, 260);
  const d2End = addDaysToDateIso(todayBrt, 263);
  const d3Start = addDaysToDateIso(todayBrt, 310);
  const d3End = addDaysToDateIso(todayBrt, 312);

  setFreeWebSearchFetcherForTests(async ({ provider }) => {
    if (provider === 'BING_NEWS_RSS') return '<rss><channel></channel></rss>';
    return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>Expo Goiânia 2027</title>
    <link>https://news.google.com/rss/articles/expo-gyn-2027</link>
    <pubDate>${new Date().toUTCString()}</pubDate>
    <source>Portal GO</source>
  </item>
  <item>
    <title>Festival Sertanejo de Goiânia</title>
    <link>https://news.google.com/rss/articles/festival-gyn-2027</link>
    <pubDate>${new Date().toUTCString()}</pubDate>
    <source>Portal GO</source>
  </item>
</channel></rss>`;
  });

  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      list: async () => ({
        models: [
          { name: 'models/gemini-2.5-flash', supportedGenerationMethods: ['generateContent'] },
        ],
      }),
      generateContent: async () => ({
        text: JSON.stringify({
          cityInfo: { name: 'Goiânia', state: 'GO', summary: 'Capital de Goiás.' },
          events: [
            {
              name: 'Expo Goiânia 2027',
              category: 'Exposição Agropecuária',
              city: 'Goiânia - GO',
              state: 'GO',
              startDate: d1Start,
              endDate: d1End,
              sourceIndex: 1,
              sourceUrl: 'https://news.google.com/rss/articles/expo-gyn-2027',
            },
            {
              name: 'Festival Sertanejo de Goiânia',
              category: 'Show',
              city: 'Goiânia - GO',
              state: 'GO',
              startDate: d2Start,
              endDate: d2End,
              sourceIndex: 2,
              sourceUrl: 'https://news.google.com/rss/articles/festival-gyn-2027',
            },
            {
              name: 'Evento Alucinado Sem Fonte Real',
              category: 'Show',
              city: 'Goiânia - GO',
              state: 'GO',
              startDate: d3Start,
              endDate: d3End,
              sourceIndex: 99,
              sourceUrl: 'https://site-inventado-alucinado.example.com/fake',
            },
          ],
        }),
        usageMetadata: { promptTokenCount: 120, candidatesTokenCount: 90, totalTokens: 210 },
      }),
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
          apiKey: 'AIzaTestE48Recall_4455',
          geminiModel: 'gemini-2.5-flash',
        }),
      });

      const searchResp = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Goiânia - GO', force: true }),
      });

      assert.equal(searchResp.status, 200);
      const data: any = await searchResp.json();
      assert.ok(Array.isArray(data.events));
      const real1 = data.events.find((e: any) => e.name === 'Expo Goiânia 2027');
      const real2 = data.events.find((e: any) => e.name === 'Festival Sertanejo de Goiânia');
      const hallucinated = data.events.find((e: any) => e.name === 'Evento Alucinado Sem Fonte Real');

      assert.equal(real1?.sourceUrl, 'https://news.google.com/rss/articles/expo-gyn-2027');
      assert.equal(real2?.sourceUrl, 'https://news.google.com/rss/articles/festival-gyn-2027');
      assert.notEqual(real1?.verificationStatus, 'UNVERIFIED');
      assert.notEqual(real2?.verificationStatus, 'UNVERIFIED');
      if (hallucinated) {
        assert.notEqual(hallucinated.verificationStatus, 'GROUNDED_VERIFIED');
      }
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});
