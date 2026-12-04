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
  GEMINI_MODEL_COOLDOWN_MS,
  buildGeminiExecutionPlan,
  clearGeminiModelCooldowns,
  executeGeminiPlanWithFailover,
  getEffectiveModelScore,
  getGeminiModelCooldownInfo,
  getGeminiModelFamily,
  getModelPriorityScore,
  isGeminiModelInCooldown,
  pickDiverseLevel3Candidates,
  rankAndFilterGeminiModels,
  recordGeminiModelCooldown,
  resolveActiveGeminiModel,
  setGeminiClientOverrideForTests,
} from '../src/services/geminiModelService';
import {
  ALLOWED_FREE_RSS_DOMAINS,
  REGIONAL_INSTITUTIONAL_DOMAINS,
  buildFreeWebSearchQueries,
  parseRssXmlItems,
  searchEventsWebFree,
  setFreeWebSearchFetcherForTests,
  validateAndNormalizeRssDateBrt,
  validateRegionalRssUrl,
} from '../src/services/freeWebSearchService';
import {
  DEFAULT_EVENT_SEARCH_CONFIG,
  addDaysToDateIso,
  formatDateBrt,
} from '../src/services/eventSearchConfigService';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa43_test_jwt_secret_77889900';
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
  const hash = await bcrypt.hash('Test43!', 6);
  const company = await prisma.company.create({
    data: {
      name: `Etapa43 Empresa ${suffix}`,
      tradeName: `Etapa43 ${suffix}`,
      cnpj: `${Math.floor(10000000000000 + Math.random() * 89999999999999)}`.slice(0, 14),
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
    },
  });
  createdCompanyIds.push(company.id);

  const superAdmin = await prisma.user.create({
    data: {
      name: `SuperAdmin E43 ${suffix}`,
      email: `super_e43_${suffix}_${randomUUID().slice(0, 6)}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      active: true,
    },
  });
  createdUserIds.push(superAdmin.id);

  const admin = await prisma.user.create({
    data: {
      name: `Admin E43 ${suffix}`,
      email: `admin_e43_${suffix}_${randomUUID().slice(0, 6)}@test.local`,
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
  clearGeminiModelCooldowns();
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

test('1. Ranking Gemini prioriza modelos rápidos e estáveis no topo, rebaixa 3.7/3.8 e Nível 3 garante até 3 variantes de famílias distintas', () => {
  clearGeminiModelCooldowns();

  const rawCatalog = [
    { name: 'models/gemini-3.8-flash', supportedActions: ['generateContent'] },
    { name: 'models/gemini-3.7-flash', supportedActions: ['generateContent'] },
    { name: 'models/gemini-3.5-flash-lite', supportedActions: ['generateContent'] },
    { name: 'models/gemini-2.5-flash-lite', supportedActions: ['generateContent'] },
    { name: 'models/gemini-2.5-flash', supportedActions: ['generateContent'] },
    { name: 'models/gemini-3-flash-preview', supportedActions: ['generateContent'] },
    { name: 'models/gemini-2.0-flash', supportedActions: ['generateContent'] },
    { name: 'models/gemini-3.5-transcribe', supportedActions: ['generateContent'] },
    { name: 'models/text-embedding-004', supportedActions: ['embedContent'] },
  ];

  const ranked = rankAndFilterGeminiModels(rawCatalog);
  const ids = ranked.map((m) => m.id);

  assert.equal(ids[0], 'gemini-3-flash-preview', 'gemini-3-flash-preview deve ficar no topo');
  assert.equal(ranked[0].recommended, true);
  assert.equal(ids[1], 'gemini-2.5-flash', 'gemini-2.5-flash deve ficar em 2º lugar no topo');

  // Flash-Lite no pelotão da frente antes de 3.7 e 3.8
  assert.ok(ids.indexOf('gemini-3.5-flash-lite') < ids.indexOf('gemini-3.7-flash'));
  assert.ok(ids.indexOf('gemini-2.5-flash-lite') < ids.indexOf('gemini-3.7-flash'));
  assert.ok(ids.indexOf('gemini-2.0-flash') < ids.indexOf('gemini-3.7-flash'));

  // 3.7 e 3.8 rebaixados para o fim da lista
  assert.ok(
    getModelPriorityScore('gemini-2.5-flash-lite') > getModelPriorityScore('gemini-3.7-flash')
  );
  assert.ok(
    getModelPriorityScore('gemini-3.7-flash') > getModelPriorityScore('gemini-3.8-flash')
  );
  assert.ok(!ids.includes('gemini-3.5-transcribe'), 'Modelos transcribe devem ser filtrados');
  assert.ok(!ids.includes('text-embedding-004'), 'Modelos embedding devem ser filtrados');

  // Nível 3 deve incluir até 3 variantes distintas com diversidade de família
  const level3FromPreview = pickDiverseLevel3Candidates(
    'gemini-3-flash-preview',
    null,
    ids,
    3
  );
  assert.equal(level3FromPreview.length, 3);
  assert.equal(
    new Set(level3FromPreview.map(getGeminiModelFamily)).size,
    3,
    'Nível 3 deve promover 3 famílias distintas'
  );
  assert.ok(level3FromPreview.includes('gemini-2.5-flash'));
  assert.ok(!level3FromPreview.includes('gemini-3.8-flash'));

  // Plano completo sem fallbackModel explícito (cenário diagnosticado de 3.7-flash sem Plano B)
  const plan = buildGeminiExecutionPlan({
    primaryApiKey: 'AIzaKeyUnitTest_1234',
    primaryModel: 'gemini-3.7-flash',
    fallbackModel: null,
    detectedModels: ids,
  });

  const level3Steps = plan.filter((s) => s.planRole === 'FALLBACK_MODEL');
  assert.equal(level3Steps.length, 3, 'Nível 3 deve conter exatamente 3 passos de fallback');
  assert.deepEqual(
    level3Steps.map((s) => s.model),
    ['gemini-3-flash-preview', 'gemini-2.5-flash', 'gemini-3.5-flash-lite']
  );
  assert.equal(
    new Set(level3Steps.map((s) => getGeminiModelFamily(s.model))).size,
    3
  );
});

test('2. Cooldown em memória de 180s em 503/Timeout rebaixa modelo temporariamente e expira após 180s + failover end-to-end em /api/events/search', async () => {
  clearGeminiModelCooldowns();
  assert.equal(GEMINI_MODEL_COOLDOWN_MS, 180_000);

  // 2a. Verificação determinística da janela exata de 180s com clock simulado
  const t0 = 1_700_000_000_000;
  recordGeminiModelCooldown('gemini-3-flash-preview', 'UNAVAILABLE', GEMINI_MODEL_COOLDOWN_MS, t0);
  recordGeminiModelCooldown('gemini-2.5-flash', 'TIMEOUT', GEMINI_MODEL_COOLDOWN_MS, t0 + 10_000);

  assert.equal(isGeminiModelInCooldown('gemini-3-flash-preview', t0 + 60_000), true);
  assert.equal(isGeminiModelInCooldown('gemini-3-flash-preview', t0 + 179_999), true);
  assert.equal(
    isGeminiModelInCooldown('gemini-3-flash-preview', t0 + 180_000),
    false,
    'Cooldown deve expirar exatamente após 180s'
  );

  // Enquanto 3-flash-preview e 2.5-flash estão em cooldown (t0 + 60s), Lite saudável sobe ao topo
  const activeScoreLite = getEffectiveModelScore('gemini-3.5-flash-lite', t0 + 60_000);
  const cooledScorePreview = getEffectiveModelScore('gemini-3-flash-preview', t0 + 60_000);
  assert.ok(activeScoreLite > cooledScorePreview);

  const planDuringCooldown = buildGeminiExecutionPlan({
    primaryApiKey: 'AIzaCooldownPlan_1111',
    primaryModel: 'gemini-3-flash-preview',
    fallbackModel: 'gemini-2.5-flash',
    detectedModels: [
      'gemini-3-flash-preview',
      'gemini-2.5-flash',
      'gemini-3.5-flash-lite',
      'gemini-2.5-flash-lite',
    ],
    now: t0 + 60_000,
  });
  assert.equal(
    planDuringCooldown[0].model,
    'gemini-3.5-flash-lite',
    'Modelo saudável fora de cooldown deve ser priorizado na frente dos modelos em cooldown'
  );
  assert.ok(
    planDuringCooldown.indexOf(
      planDuringCooldown.find((s) => s.model === 'gemini-2.5-flash-lite')!
    ) <
      planDuringCooldown.indexOf(
        planDuringCooldown.find((s) => s.model === 'gemini-3-flash-preview')!
      )
  );

  // Após vencerem 180s para ambos (t0 + 200_000), 3-flash-preview volta ao topo
  const planAfterRecovery = buildGeminiExecutionPlan({
    primaryApiKey: 'AIzaCooldownPlan_1111',
    primaryModel: 'gemini-3-flash-preview',
    fallbackModel: 'gemini-2.5-flash',
    detectedModels: [
      'gemini-3-flash-preview',
      'gemini-2.5-flash',
      'gemini-3.5-flash-lite',
    ],
    now: t0 + 200_000,
  });
  assert.equal(planAfterRecovery[0].model, 'gemini-3-flash-preview');

  // 2b. executeGeminiPlanWithFailover grava cooldown automaticamente em 503
  clearGeminiModelCooldowns();
  const plan503 = buildGeminiExecutionPlan({
    primaryApiKey: 'AIzaCooldownExec_2222',
    primaryModel: 'gemini-3.7-flash',
    detectedModels: ['gemini-3.7-flash', 'gemini-3-flash-preview', 'gemini-2.5-flash'],
  });
  const failoverOut = await executeGeminiPlanWithFailover({
    plan: plan503,
    executeStep: async (step) => {
      if (step.model === 'gemini-3.7-flash') {
        const e: any = new Error('UNAVAILABLE: high demand');
        e.status = 503;
        throw e;
      }
      return { ok: true, model: step.model };
    },
  });
  assert.equal(failoverOut.usedStep.model, 'gemini-3-flash-preview');
  assert.equal(isGeminiModelInCooldown('gemini-3.7-flash'), true);
  assert.equal(getGeminiModelCooldownInfo('gemini-3.7-flash').reason, 'UNAVAILABLE');
  assert.equal(isGeminiModelInCooldown('gemini-3-flash-preview'), false);

  // 2c. Integração HTTP real em /api/events/search com cenário idêntico ao incidente (3.7-flash dando 503 sem Plano B)
  clearGeminiModelCooldowns();
  const { company, superAdminToken, adminToken } = await seedCompanyAndUsers('cooldown-e2e');
  const todayBrt = formatDateBrt();
  const evStart = addDaysToDateIso(todayBrt, 15);
  const evEnd = addDaysToDateIso(evStart, 4);

  setFreeWebSearchFetcherForTests(async () => `<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <item>
        <title>Exposição Regional Rio Verde confirma agenda oficial</title>
        <link>https://www.rioverde.go.gov.br/eventos/expo-2026</link>
        <description>Programação entre ${evStart} e ${evEnd}.</description>
      </item>
    </channel></rss>`);

  const calledModels: string[] = [];
  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      list: async () => ({
        models: [
          { name: 'models/gemini-3.8-flash', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-3.7-flash', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-3-flash-preview', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-2.5-flash', supportedGenerationMethods: ['generateContent'] },
          { name: 'models/gemini-3.5-flash-lite', supportedGenerationMethods: ['generateContent'] },
        ],
      }),
      generateContent: async (req: any) => {
        calledModels.push(req.model);
        if (req.model === 'gemini-3.7-flash' || req.model === 'gemini-3.8-flash') {
          const err: any = new Error('This model is currently experiencing high demand.');
          err.status = 503;
          throw err;
        }
        return {
          text: JSON.stringify({
            cityInfo: { name: 'Rio Verde', state: 'GO', summary: 'Polo agroindustrial.' },
            events: [
              {
                name: 'Exposição Regional Rio Verde',
                category: 'Exposição Agropecuária',
                city: 'Rio Verde - GO',
                state: 'GO',
                startDate: evStart,
                endDate: evEnd,
                sourceIndex: 1,
                sourceUrl: 'https://www.rioverde.go.gov.br/eventos/expo-2026',
              },
            ],
          }),
          usageMetadata: { promptTokenCount: 110, candidatesTokenCount: 60, totalTokens: 170 },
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
            apiKey: 'AIzaTestE43CooldownPrimary_7777',
            geminiModel: 'gemini-3.7-flash',
          }),
        }
      );
      assert.equal(saveResp.status, 200);

      // Popula detectedGeminiModels como na produção (sem Plano B)
      await prisma.companyIntegration.update({
        where: {
          companyId_category_environment: {
            companyId: company.id,
            category: 'AI_RESEARCH',
            environment: 'PRODUCTION',
          },
        },
        data: {
          configMetadata: {
            geminiModel: 'gemini-3.7-flash',
            detectedGeminiModels: [
              'gemini-3.8-flash',
              'gemini-3.7-flash',
              'gemini-3-flash-preview',
              'gemini-2.5-flash',
              'gemini-3.5-flash-lite',
            ],
          },
        },
      });

      const resp1 = await fetch(`${baseUrl}/api/events/search?force=true`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${adminToken}`,
        },
        body: JSON.stringify({ city: 'Rio Verde - GO', force: true }),
      });
      assert.equal(resp1.status, 200);
      const body1: any = await resp1.json();
      assert.equal(body1.searchMeta?.usedModel, 'gemini-3-flash-preview');
      assert.equal(body1.searchMeta?.failoverUsed, true);
      assert.equal(isGeminiModelInCooldown('gemini-3.7-flash'), true);
      assert.deepEqual(calledModels.slice(0, 2), ['gemini-3.7-flash', 'gemini-3-flash-preview']);

      // Confirma que resolveActiveGeminiModel pula modelo ainda em cooldown caso configurado em outra chamada
      const resolvedDuringCooldown = await resolveActiveGeminiModel({
        companyId: company.id,
        apiKey: 'AIzaTestE43CooldownPrimary_7777',
      });
      assert.notEqual(resolvedDuringCooldown.model, 'gemini-3.7-flash');
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('3. Fontes regionais institucionais na whitelist anti-SSRF + consultas focadas por região e modalidade', async () => {
  // Verifica presença explícita de prefeituras, diários oficiais e sindicatos rurais na whitelist
  assert.ok(REGIONAL_INSTITUTIONAL_DOMAINS.municipalPortals.length >= 10);
  assert.ok(REGIONAL_INSTITUTIONAL_DOMAINS.officialGazettes.length >= 10);
  assert.ok(REGIONAL_INSTITUTIONAL_DOMAINS.ruralSyndicates.length >= 10);
  for (const domain of [
    ...REGIONAL_INSTITUTIONAL_DOMAINS.municipalPortals,
    ...REGIONAL_INSTITUTIONAL_DOMAINS.officialGazettes,
    ...REGIONAL_INSTITUTIONAL_DOMAINS.ruralSyndicates,
  ]) {
    assert.ok(
      ALLOWED_FREE_RSS_DOMAINS.includes(domain),
      `Domínio institucional '${domain}' deve constar em ALLOWED_FREE_RSS_DOMAINS`
    );
  }

  // URLs oficiais válidas passam na validação anti-SSRF
  for (const okUrl of [
    'https://www.rioverde.go.gov.br/rss/eventos.xml',
    'https://www.diariomunicipal.com.br/agm/feed',
    'https://sistemafaeg.org.br/rss/noticias',
    'https://www.cnabrasil.org.br/eventos/rss',
    'https://prefeitura.campogrande.ms.gov.br/feed',
  ]) {
    const check = await validateRegionalRssUrl(okUrl);
    assert.equal(check.valid, true, `Esperava URL institucional válida: ${okUrl} -> ${check.error}`);
  }

  // Tentativas de SSRF / domínios arbitrários / spoofing são estritamente bloqueadas
  for (const blockedUrl of [
    'http://127.0.0.1:8080/feed',
    'http://localhost:3000/rss',
    'https://169.254.169.254/latest/meta-data',
    'https://10.0.0.12/rss',
    'https://192.168.1.10/rss',
    'https://gov.br.evil-domain.com/rss',
    'https://blog-desconhecido-qualquer.com.br/feed',
  ]) {
    const check = await validateRegionalRssUrl(blockedUrl);
    assert.equal(check.valid, false, `Esperava bloqueio anti-SSRF em: ${blockedUrl}`);
  }

  // Consultas combinando região + modalidade + fontes institucionais oficiais
  const refDate = new Date('2026-12-04T15:00:00Z');
  const cityQueries = buildFreeWebSearchQueries({
    mode: 'CITY',
    city: 'Rio Verde - GO',
    config: DEFAULT_EVENT_SEARCH_CONFIG,
    referenceDate: refDate,
  });
  assert.equal(cityQueries.length, 5);
  assert.ok(
    cityQueries.some(
      (q) =>
        q.includes('"Rio Verde - GO"') &&
        q.includes('site:gov.br') &&
        q.includes('site:diariomunicipal.com.br') &&
        q.includes('prefeitura') &&
        q.includes('"festa municipal"')
    ),
    'Deve gerar consulta para portais de prefeituras e diários oficiais combinada com modalidades'
  );
  assert.ok(
    cityQueries.some(
      (q) =>
        q.includes('"Rio Verde - GO"') &&
        q.includes('"sindicato rural"') &&
        q.includes('site:cnabrasil.org.br') &&
        q.includes('site:sistemafaeg.org.br') &&
        q.includes('expoagro')
    ),
    'Deve gerar consulta para sindicatos rurais e federação estadual (GO) combinada com modalidades rurais'
  );

  const radarQueries = buildFreeWebSearchQueries({
    mode: 'STATE_RADAR',
    stateUF: 'MT',
    config: DEFAULT_EVENT_SEARCH_CONFIG,
    referenceDate: refDate,
  });
  assert.ok(
    radarQueries.some(
      (q) =>
        q.includes('"Mato Grosso"') &&
        q.includes('site:mt.gov.br') &&
        q.includes('site:sistemafamato.org.br') ||
        (radarQueries[3].includes('site:mt.gov.br') &&
          radarQueries[4].includes('site:sistemafamato.org.br'))
    ),
    'Radar MT deve combinar região com fontes oficiais de MT (mt.gov.br e sistemafamato.org.br)'
  );
});

test('4. Parser XML aplica deduplicação rigorosa e validação estrita de datas no fuso de Brasília (-03:00)', async () => {
  const refDate = new Date('2026-12-04T18:00:00Z'); // 15:00 BRT de 2026-12-04

  // Validação unitária de datas em BRT (-03:00)
  const lateUtc = validateAndNormalizeRssDateBrt('2026-12-05T01:30:00Z', { referenceDate: refDate });
  assert.equal(lateUtc.valid, true);
  assert.equal(lateUtc.dateBrt, '2026-12-04');
  assert.equal(lateUtc.isoBrt, '2026-12-04T22:30:00-03:00');

  const brNoTz = validateAndNormalizeRssDateBrt('04/12/2026 20:15', { referenceDate: refDate });
  assert.equal(brNoTz.valid, true);
  assert.equal(brNoTz.dateBrt, '2026-12-04');
  assert.equal(brNoTz.isoBrt, '2026-12-04T20:15:00-03:00');

  const impossibleFeb30 = validateAndNormalizeRssDateBrt('2026-02-30T10:00:00Z', { referenceDate: refDate });
  assert.equal(impossibleFeb30.valid, false, 'Não pode permitir rollover silencioso de 30 de fevereiro');

  const sampleXml = `<?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
      <item>
        <title>ExpoAgro Rio Verde abre vendas e confirma shows nacionais - Prefeitura de Rio Verde</title>
        <link>https://www.rioverde.go.gov.br/noticias/expoagro-2026?utm_source=rss&amp;fbclid=abc123</link>
        <pubDate>2026-12-05T01:30:00Z</pubDate>
        <description>Programação oficial no Parque de Exposições em Rio Verde.</description>
        <source>Prefeitura de Rio Verde</source>
      </item>
      <item>
        <title>ExpoAgro Rio Verde abre vendas e confirma shows nacionais (Cópia com UTM)</title>
        <link>https://rioverde.go.gov.br/noticias/expoagro-2026/?gclid=zzz999</link>
        <pubDate>2026-12-04 22:30:00</pubDate>
        <description>Duplicata por URL canônica mesmo após remoção de www/trailing slash/tracking.</description>
      </item>
      <item>
        <title>ExpoAgro Rio Verde abre vendas e confirma shows nacionais | Diário Oficial GO</title>
        <link>https://diariooficial.go.gov.br/edicao/9876-expoagro</link>
        <pubDate>2026-12-04T21:00:00-03:00</pubDate>
        <description>Duplicata por título idêntico ao item anterior após normalização de veículo.</description>
      </item>
      <item>
        <title>Leilão e Cavalgada Tradicional do Sindicato Rural de Jataí</title>
        <link>https://sistemafaeg.org.br/eventos/cavalgada-jatai-2026</link>
        <pubDate>04/12/2026 19:45</pubDate>
        <description>Evento oficial rural em Jataí - GO.</description>
        <source>Sistema FAEG</source>
      </item>
      <item>
        <title>Notícia com Data Impossível 30 de Fevereiro</title>
        <link>https://news.google.com/rss/articles/data-invalida-feb30</link>
        <pubDate>2026-02-30T12:00:00Z</pubDate>
      </item>
      <item>
        <title>Arquivo Antigo de 2023 Fora da Janela BRT</title>
        <link>https://news.google.com/rss/articles/arquivo-2023</link>
        <pubDate>Wed, 10 May 2023 12:00:00 GMT</pubDate>
      </item>
      <item>
        <title>Publicação Futura Absurda Além da Janela</title>
        <link>https://news.google.com/rss/articles/futuro-2027</link>
        <pubDate>2027-06-15T12:00:00-03:00</pubDate>
      </item>
    </channel></rss>`;

  const parsed = parseRssXmlItems(sampleXml, 'REGIONAL_INSTITUTIONAL_RSS', {
    referenceDate: refDate,
  });

  assert.equal(parsed.length, 2, 'Deve manter apenas os 2 itens válidos após deduplicação e filtro de datas BRT');

  assert.equal(parsed[0].sourceCategory, 'MUNICIPAL_PORTAL');
  assert.equal(parsed[0].publishedDateBrt, '2026-12-04');
  assert.equal(parsed[0].publishedAt, '2026-12-04T22:30:00-03:00');

  assert.equal(parsed[1].sourceCategory, 'RURAL_SYNDICATE');
  assert.equal(parsed[1].publishedDateBrt, '2026-12-04');
  assert.equal(parsed[1].publishedAt, '2026-12-04T19:45:00-03:00');

  // Integração searchEventsWebFree com deduplicação global cross-feed e filtro de datas BRT
  setFreeWebSearchFetcherForTests(async ({ provider }) => {
    if (provider === 'GOOGLE_NEWS_RSS') return sampleXml;
    return `<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel>
      <item>
        <title>Festa do Município de Rio Verde no Diário Oficial</title>
        <link>https://www.diariomunicipal.com.br/agm/festa-rio-verde</link>
        <pubDate>2026-12-04T14:00:00-03:00</pubDate>
      </item>
    </channel></rss>`;
  });

  try {
    const out = await searchEventsWebFree({
      mode: 'CITY',
      city: 'Rio Verde - GO',
      config: DEFAULT_EVENT_SEARCH_CONFIG,
      referenceDate: refDate,
    });
    assert.equal(out.items.length, 3);
    assert.ok(out.items.some((i) => i.sourceCategory === 'MUNICIPAL_PORTAL'));
    assert.ok(out.items.some((i) => i.sourceCategory === 'RURAL_SYNDICATE'));
    assert.ok(out.items.some((i) => i.sourceCategory === 'OFFICIAL_GAZETTE'));
    assert.ok(out.queries.length === 5);
  } finally {
    setFreeWebSearchFetcherForTests(null);
  }
});
