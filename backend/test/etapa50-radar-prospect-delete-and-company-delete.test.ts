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
import { clearGeminiModelCooldowns } from '../src/services/geminiModelService';
import {
  buildFreeWebSearchQueries,
  setFreeWebSearchFetcherForTests,
} from '../src/services/freeWebSearchService';
import {
  DEFAULT_EVENT_SEARCH_CONFIG,
  addDaysToDateIso,
  formatDateBrt,
} from '../src/services/eventSearchConfigService';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa50_test_jwt_secret_55667788';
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

async function createCompanyWithAdmin(label: string) {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test50!', 6);
  const company = await prisma.company.create({
    data: {
      name: `Etapa50 ${label} ${suffix}`,
      tradeName: `E50 ${label} ${suffix}`,
      cnpj: `${Math.floor(10000000000000 + Math.random() * 89999999999999)}`.slice(0, 14),
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
    },
  });
  createdCompanyIds.push(company.id);

  const admin = await prisma.user.create({
    data: {
      name: `Admin ${label} ${suffix}`,
      email: `admin_e50_${label.toLowerCase()}_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(admin.id);

  return {
    company,
    admin,
    adminToken: signToken({
      id: admin.id,
      role: 'ADMIN',
      companyId: company.id,
      name: admin.name,
    }),
  };
}

after(async () => {
  setFreeWebSearchFetcherForTests(null);
  setEventSearchAiClientOverrideForTests(null);
  clearGeminiModelCooldowns();

  for (const companyId of createdCompanyIds) {
    clearCompanyCityScoutCache(companyId);
    const exists = await prisma.company.findUnique({ where: { id: companyId } }).catch(() => null);
    if (!exists) continue;
    await prisma.cost.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.commercialEvent.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.apiUsageLog.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.apiUsageRecord.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.companyEventSearchConfig.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.companyIntegration.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.stateRadarCache.deleteMany({
      where: { state: { contains: `:${companyId}:` } },
    }).catch(() => {});
    await prisma.team.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.user.deleteMany({ where: { companyId } }).catch(() => {});
    await prisma.company.delete({ where: { id: companyId } }).catch(() => {});
  }
  if (createdUserIds.length > 0) {
    await prisma.user.deleteMany({ where: { id: { in: createdUserIds } } }).catch(() => {});
  }
  await disconnectPrisma();
});

test('1. Expansão de consultas estaduais (MT/MS/RR/GO) + portais/bilheterias + preservação de interior e métricas de funil sem alucinação', async () => {
  clearGeminiModelCooldowns();
  const refDate = new Date('2026-12-05T15:00:00Z');
  const cfg380 = { ...DEFAULT_EVENT_SEARCH_CONFIG, horizonDays: 380 };

  const expectedByUf: Array<{ uf: string; stateName: string; hubs: string[] }> = [
    { uf: 'MT', stateName: 'Mato Grosso', hubs: ['Cuiabá', 'Sinop', 'Rondonópolis', 'Sorriso'] },
    { uf: 'MS', stateName: 'Mato Grosso do Sul', hubs: ['Campo Grande', 'Dourados', 'Três Lagoas'] },
    { uf: 'RR', stateName: 'Roraima', hubs: ['Boa Vista'] },
    { uf: 'GO', stateName: 'Goiás', hubs: ['Goiânia', 'Anápolis', 'Rio Verde', 'Aparecida de Goiânia'] },
  ];

  for (const spec of expectedByUf) {
    const queries = buildFreeWebSearchQueries({
      mode: 'STATE_RADAR',
      stateUF: spec.uf,
      config: cfg380,
      referenceDate: refDate,
    });
    const joined = queries.join('\n');
    assert.ok(joined.includes(spec.stateName), `UF ${spec.uf} deve incluir "${spec.stateName}"`);
    assert.ok(joined.includes(spec.uf), `UF ${spec.uf} deve incluir sigla "${spec.uf}"`);
    for (const hub of spec.hubs) {
      assert.ok(joined.includes(hub), `UF ${spec.uf} deve incluir cidade polo "${hub}"`);
    }
    assert.ok(joined.includes('Sympla'), 'Deve incluir consultas dedicadas a bilheterias (Sympla)');
    assert.ok(joined.includes('Bilheteria Digital'), 'Deve incluir Bilheteria Digital');
    assert.ok(joined.includes('Guichê Web'), 'Deve incluir Guichê Web');
    assert.ok(joined.includes('BaladaAPP'), 'Deve incluir BaladaAPP');
    assert.ok(joined.includes('Eventim'), 'Deve incluir Eventim');
    assert.ok(joined.includes('Ingresse'), 'Deve incluir Ingresse');
    assert.ok(joined.includes('formatura') && joined.includes('congresso'), 'Deve cobrir formaturas e congressos');
  }

  // Valida também no modo CITY para Goiânia/GO
  const gynQueries = buildFreeWebSearchQueries({
    mode: 'CITY',
    city: 'Goiânia - GO',
    config: cfg380,
    referenceDate: refDate,
  });
  assert.ok(gynQueries.some((q) => q.includes('Sympla') && q.includes('Ingresse')));

  // Integração GET /api/events/state-radar?state=MT preservando interior (Sinop/Rondonópolis), redirect Bing e métricas de funil
  const { company, adminToken } = await createCompanyWithAdmin('RadarMT');
  const saHash = await bcrypt.hash('Sa50!', 6);
  const saUser = await prisma.user.create({
    data: {
      name: 'SuperAdmin Radar E50',
      email: `sa_radar_${randomUUID().slice(0, 8)}@test.local`,
      password: saHash,
      role: 'SUPER_ADMIN',
      companyId: null,
      active: true,
    },
  });
  createdUserIds.push(saUser.id);
  const saToken = signToken({ id: saUser.id, role: 'SUPER_ADMIN', companyId: null, name: saUser.name });

  const todayBrt = formatDateBrt(new Date());
  const d1 = addDaysToDateIso(todayBrt, 40);
  const d2 = addDaysToDateIso(todayBrt, 95);
  const d3 = addDaysToDateIso(todayBrt, 160);
  const bingRedirectLink =
    'https://www.bing.com/news/apiclick.aspx?tid=123&url=https%3A%2F%2Fwww.sympla.com.br%2Fevento%2Fexponop-sinop-mt&utm_source=bing';

  setFreeWebSearchFetcherForTests(async ({ provider }) => {
    if (provider === 'BING_NEWS_RSS') {
      return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>Exponop Sinop MT confirma rodeio e shows</title>
    <link>${bingRedirectLink}</link>
    <pubDate>${new Date().toUTCString()}</pubDate>
    <source>Sympla</source>
  </item>
</channel></rss>`;
    }
    return `<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <item>
    <title>Exposul Rondonópolis MT anuncia agenda oficial</title>
    <link>https://news.google.com/rss/articles/exposul-rondonopolis-mt?oc=5</link>
    <pubDate>${new Date().toUTCString()}</pubDate>
    <source>Portal MT</source>
  </item>
</channel></rss>`;
  });

  setEventSearchAiClientOverrideForTests(() => ({
    models: {
      list: async () => ({
        models: [{ name: 'models/gemini-2.5-flash', supportedGenerationMethods: ['generateContent'] }],
      }),
      generateContent: async () => ({
        text: JSON.stringify({
          events: [
            {
              name: 'Exponop Sinop',
              category: 'Exposição Agropecuária',
              city: 'Sinop',
              state: 'MT',
              startDate: d1,
              endDate: addDaysToDateIso(d1, 4),
              sourceIndex: 1,
              sourceUrl: 'https://www.sympla.com.br/evento/exponop-sinop-mt',
            },
            {
              name: 'Exposul Rondonópolis',
              category: 'Exposição Agropecuária',
              city: 'Rondonópolis - MT',
              state: 'MT',
              startDate: d2,
              endDate: addDaysToDateIso(d2, 5),
              sourceIndex: 2,
              sourceUrl: 'https://news.google.com/rss/articles/exposul-rondonopolis-mt',
            },
            {
              name: 'Show Inventado Sem Link Real',
              category: 'Show',
              city: 'Cuiabá - MT',
              state: 'MT',
              startDate: d3,
              endDate: addDaysToDateIso(d3, 1),
              sourceIndex: 99,
              sourceUrl: 'https://evento-alucinado.example.com/fake',
            },
          ],
        }),
        usageMetadata: { promptTokenCount: 140, candidatesTokenCount: 110, totalTokens: 250 },
      }),
    },
  }));

  try {
    await withServer(async (baseUrl) => {
      await fetch(`${baseUrl}/api/superadmin/companies/${company.id}/integrations/gemini`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${saToken}` },
        body: JSON.stringify({ apiKey: 'AIzaTestE50Radar_1234', geminiModel: 'gemini-2.5-flash' }),
      });

      const resp = await fetch(`${baseUrl}/api/events/state-radar?state=MT&force=true`, {
        headers: { Authorization: `Bearer ${adminToken}` },
      });
      assert.equal(resp.status, 200);
      const data: any = await resp.json();

      assert.ok(Array.isArray(data.events));
      const sinop = data.events.find((e: any) => e.name === 'Exponop Sinop');
      const rondonopolis = data.events.find((e: any) => e.name === 'Exposul Rondonópolis');
      const fake = data.events.find((e: any) => e.name === 'Show Inventado Sem Link Real');

      assert.ok(sinop, 'Deve preservar evento de cidade do interior (Sinop)');
      assert.equal(sinop.city, 'Sinop - MT');
      assert.equal(sinop.verificationStatus, 'VERIFIED_SOURCE');

      assert.ok(rondonopolis, 'Deve preservar evento de Rondonópolis - MT');
      assert.equal(rondonopolis.verificationStatus, 'VERIFIED_SOURCE');

      if (fake) {
        assert.notEqual(fake.verificationStatus, 'VERIFIED_SOURCE');
      }

      const funnel = data.searchMeta?.funnelMetrics;
      assert.ok(funnel, 'searchMeta.funnelMetrics deve ser preenchido');
      assert.ok(funnel.rawItemsCollected >= 2);
      assert.ok(funnel.sentToGemini >= 2);
      assert.equal(funnel.extractedByGemini, 3);
      assert.ok(funnel.afterPostFilters >= 2);
    });
  } finally {
    setFreeWebSearchFetcherForTests(null);
    setEventSearchAiClientOverrideForTests(null);
  }
});

test('2. Exclusão de evento em Meus Prospectos (DELETE /api/events/:id) desvincula custos, retorna 200 e isola empresas', async () => {
  const ctxA = await createCompanyWithAdmin('ProspectA');
  const ctxB = await createCompanyWithAdmin('ProspectB');

  const prospect = await prisma.commercialEvent.create({
    data: {
      name: 'Expo Prospecto Teste E50',
      city: 'Goiânia - GO',
      category: 'Exposição Agropecuária',
      score: 'HIGH',
      isProspect: true,
      companyId: ctxA.company.id,
    },
  });

  // Vincula um Cost ao evento para garantir que a exclusão em $transaction desvincula sem erro de FK
  const linkedCost = await prisma.cost.create({
    data: {
      amount: 350,
      category: 'VIAGEM',
      description: 'Custo planejado vinculado ao evento',
      userId: ctxA.admin.id,
      companyId: ctxA.company.id,
      eventId: prospect.id,
      status: 'PLANNED',
    },
  });

  await withServer(async (baseUrl) => {
    // Empresa B não pode excluir prospecto da Empresa A (403)
    const crossResp = await fetch(`${baseUrl}/api/events/${prospect.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${ctxB.adminToken}` },
    });
    assert.equal(crossResp.status, 403);

    // Empresa A exclui com sucesso (200)
    const delResp = await fetch(`${baseUrl}/api/events/${prospect.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${ctxA.adminToken}` },
    });
    assert.equal(delResp.status, 200);
    const delJson: any = await delResp.json();
    assert.equal(delJson.success, true);
    assert.equal(delJson.deletedId, prospect.id);

    // Segunda tentativa retorna 404
    const notFoundResp = await fetch(`${baseUrl}/api/events/${prospect.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${ctxA.adminToken}` },
    });
    assert.equal(notFoundResp.status, 404);
  });

  const stillExists = await prisma.commercialEvent.findUnique({ where: { id: prospect.id } });
  assert.equal(stillExists, null);

  const reloadedCost = await prisma.cost.findUnique({ where: { id: linkedCost.id } });
  assert.ok(reloadedCost);
  assert.equal(reloadedCost.eventId, null, 'Cost deve ser preservado com eventId desvinculado');
});

test('3. Exclusão segura de empresa via DELETE /api/superadmin/companies/:id (200 isolado, 403 não-SuperAdmin, 400 própria empresa)', async () => {
  const ctxOwn = await createCompanyWithAdmin('OwnSA');
  const ctxTarget = await createCompanyWithAdmin('TargetDel');
  const ctxPreserved = await createCompanyWithAdmin('Preserved');

  const saHash = await bcrypt.hash('SaPass50!', 6);
  const superAdmin = await prisma.user.create({
    data: {
      name: 'SuperAdmin Principal E50',
      email: `sa_main_e50_${randomUUID().slice(0, 8)}@test.local`,
      password: saHash,
      role: 'SUPER_ADMIN',
      companyId: ctxOwn.company.id,
      active: true,
    },
  });
  createdUserIds.push(superAdmin.id);
  const superAdminToken = signToken({
    id: superAdmin.id,
    role: 'SUPER_ADMIN',
    companyId: ctxOwn.company.id,
    name: superAdmin.name,
  });

  // Popula dados dependentes na empresa alvo e na empresa preservada
  const targetTeam = await prisma.team.create({
    data: {
      name: 'Equipe Alvo E50',
      prefix: `E50-${randomUUID().slice(0, 6)}`,
      companyId: ctxTarget.company.id,
    },
  });
  await prisma.user.update({
    where: { id: ctxTarget.admin.id },
    data: { teamId: targetTeam.id },
  });
  await prisma.commercialEvent.create({
    data: {
      name: 'Evento Empresa Alvo',
      city: 'Cuiabá - MT',
      category: 'Show',
      score: 'HIGH',
      companyId: ctxTarget.company.id,
    },
  });
  const preservedEvent = await prisma.commercialEvent.create({
    data: {
      name: 'Evento Empresa Preservada',
      city: 'Goiânia - GO',
      category: 'Feira',
      score: 'HIGH',
      companyId: ctxPreserved.company.id,
    },
  });

  await withServer(async (baseUrl) => {
    // 3a. Acesso estritamente restrito a SUPER_ADMIN -> ADMIN recebe 403
    const forbiddenResp = await fetch(`${baseUrl}/api/superadmin/companies/${ctxTarget.company.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${ctxTarget.adminToken}` },
    });
    assert.equal(forbiddenResp.status, 403);

    // 3b. Etapa 66: SuperAdmin independente pode excluir inclusive a empresa anteriormente vinculada a ele,
    // sendo desvinculado para companyId = null sem perder seu próprio acesso
    const selfResp = await fetch(`${baseUrl}/api/superadmin/companies/${ctxOwn.company.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${superAdminToken}` },
    });
    assert.equal(selfResp.status, 200);
    const survivingSuperAdmin = await prisma.user.findUnique({ where: { id: superAdmin.id } });
    assert.ok(survivingSuperAdmin, 'SUPER_ADMIN deve permanecer intacto após excluir a empresa vinculada');
    assert.equal(survivingSuperAdmin.companyId, null, 'SUPER_ADMIN deve ser desvinculado para companyId = null');

    // 3c. Empresa inexistente -> 404
    const missingResp = await fetch(`${baseUrl}/api/superadmin/companies/${randomUUID()}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${superAdminToken}` },
    });
    assert.equal(missingResp.status, 404);

    // 3d. Exclusão atômica bem-sucedida da empresa alvo -> 200
    const deleteResp = await fetch(`${baseUrl}/api/superadmin/companies/${ctxTarget.company.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${superAdminToken}` },
    });
    assert.equal(deleteResp.status, 200);
    const deleteJson: any = await deleteResp.json();
    assert.equal(deleteJson.success, true);
    assert.equal(deleteJson.deletedCompany?.id, ctxTarget.company.id);
    assert.equal(deleteJson.deletedCompany?.name, ctxTarget.company.name);
  });

  // Confirma exclusão da empresa alvo e preservação total da empresa não relacionada
  assert.equal(
    await prisma.company.findUnique({ where: { id: ctxTarget.company.id } }),
    null
  );
  assert.equal(
    await prisma.user.findUnique({ where: { id: ctxTarget.admin.id } }),
    null
  );
  assert.ok(await prisma.company.findUnique({ where: { id: ctxPreserved.company.id } }));
  assert.ok(await prisma.commercialEvent.findUnique({ where: { id: preservedEvent.id } }));

  // Confirma registro de auditoria operacional
  const audit = await prisma.operationalAuditEvent.findFirst({
    where: {
      action: 'SUPERADMIN_COMPANY_DELETED',
      entityId: ctxTarget.company.id,
      authorUserId: superAdmin.id,
    },
  });
  assert.ok(audit, 'Deve registrar auditoria operacional com ator e empresa excluída');
  assert.equal(audit.entityReference, ctxTarget.company.name);
  await prisma.operationalAuditEvent.delete({ where: { id: audit.id } }).catch(() => {});
});
