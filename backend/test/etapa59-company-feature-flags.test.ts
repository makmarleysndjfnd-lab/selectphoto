import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import authRoutes from '../src/routes/auth';
import ownerRoutes from '../src/routes/owner';
import superadminRoutes from '../src/routes/superadmin';
import companyOperationalConfigRoutes from '../src/routes/companyOperationalConfig';
import fleetRoutes from '../src/routes/fleet';
import eventsRoutes from '../src/routes/events';
import usersRoutes from '../src/routes/users';
import creditRoutes from '../src/routes/credit';
import clientsRoutes from '../src/routes/clients';
import salesRoutes from '../src/routes/sales';
import stockRoutes from '../src/routes/stock';
import {
  COMPANY_FEATURE_KEYS,
  CompanyFeaturesValidationError,
  getCompanyFeatureCatalogPayload,
  invalidateCompanyFeaturesCache,
  normalizeAndValidateCompanyFeatures,
  resolveCompanyFeatures,
} from '../src/services/companyFeaturesService';
import { checkWarranties } from '../src/jobs/warrantyCron';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa59_test_jwt_secret_11223344';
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
  app.use('/api/auth', authRoutes);
  app.use('/api/owner', ownerRoutes);
  app.use('/api/superadmin', superadminRoutes);
  app.use('/api/company', companyOperationalConfigRoutes);
  app.use('/api/fleet', fleetRoutes);
  app.use('/api/events', eventsRoutes);
  app.use('/api/users', usersRoutes);
  app.use('/api/credit', creditRoutes);
  app.use('/api/clients', clientsRoutes);
  app.use('/api/sales', salesRoutes);
  app.use('/api/stock', stockRoutes);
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

async function createTestSuperAdmin() {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Super59!', 6);
  const company = await prisma.company.create({
    data: {
      name: `Etapa59 HQ ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
    },
  });
  createdCompanyIds.push(company.id);

  const user = await prisma.user.create({
    data: {
      name: `SuperAdmin ${suffix}`,
      email: `super_e59_${suffix}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(user.id);

  await prisma.ownerCapability.createMany({
    data: [
      { userId: user.id, capability: 'CONTRACT_MANAGEMENT' },
      { userId: user.id, capability: 'PLATFORM_FINANCE' },
    ],
  });

  const token = signToken({
    id: user.id,
    role: 'SUPER_ADMIN',
    companyId: company.id,
    name: user.name,
  });

  return { company, user, token, password: 'Super59!' };
}

after(async () => {
  try {
    for (const cid of createdCompanyIds) {
      await prisma.notification.deleteMany({ where: { companyId: cid } });
      await prisma.salePayment.deleteMany({ where: { sale: { companyId: cid } } });
      await prisma.sale.deleteMany({ where: { companyId: cid } });
      await prisma.clientTimeline.deleteMany({ where: { client: { companyId: cid } } });
      await prisma.child.deleteMany({ where: { client: { companyId: cid } } });
      await prisma.client.deleteMany({ where: { companyId: cid } });
      await prisma.carChecklist.deleteMany({ where: { car: { companyId: cid } } });
      await prisma.car.deleteMany({ where: { companyId: cid } });
      await prisma.companyPlatformRate.deleteMany({ where: { companyId: cid } });
      await prisma.contractAuditEvent.deleteMany({ where: { companyId: cid } });
      await prisma.operationalAuditEvent.deleteMany({ where: { companyId: cid } });
    }
    if (createdUserIds.length > 0) {
      await prisma.stepUpSession.deleteMany({ where: { userId: { in: createdUserIds } } });
      await prisma.ownerCapability.deleteMany({ where: { userId: { in: createdUserIds } } });
      await prisma.contractAuditEvent.deleteMany({ where: { authorUserId: { in: createdUserIds } } });
      await prisma.operationalAuditEvent.deleteMany({ where: { authorUserId: { in: createdUserIds } } });
    }
    if (createdCompanyIds.length > 0) {
      await prisma.user.deleteMany({ where: { companyId: { in: createdCompanyIds } } });
      await prisma.company.deleteMany({ where: { id: { in: createdCompanyIds } } });
    }
  } finally {
    await disconnectPrisma();
  }
});

test('1. Motor de 32 flags: retrocompatibilidade FULL, presets e cascatas de dependência', () => {
  const catalog = getCompanyFeatureCatalogPayload();
  assert.equal(catalog.totalFeatures, 32);
  assert.equal(COMPANY_FEATURE_KEYS.length, 32);
  assert.equal(catalog.presets.length, 3);

  // Empresa legada com featureFlags = null mantém 100% ativo
  const legacy = resolveCompanyFeatures(null, 'FULL');
  assert.equal(legacy.planPreset, 'FULL');
  assert.equal(legacy.soloMode, false);
  assert.equal(legacy.enabledCount, 32);
  for (const key of COMPANY_FEATURE_KEYS) {
    assert.equal(legacy.features[key], true, `Flag legada ${key} deve ser true`);
  }

  // Preset SOLO_SELLER
  const solo = normalizeAndValidateCompanyFeatures(undefined, 'SOLO_SELLER');
  assert.equal(solo.planPreset, 'SOLO_SELLER');
  assert.equal(solo.soloMode, true);
  assert.equal(solo.features.funcionariosEquipes, false);
  assert.equal(solo.features.rotasLotes, false);
  assert.equal(solo.features.rebolo, false);
  assert.equal(solo.features.estoqueVirgem, false);
  assert.equal(solo.features.moduloFotografo, false);
  assert.equal(solo.features.crediario, true);
  assert.equal(solo.features.boletosAsaas, true);
  assert.equal(solo.features.naoVenda, true);

  // Cascata de crediario=false desliga boletosAsaas, renegociacao, serasa
  const noCredit = normalizeAndValidateCompanyFeatures({ crediario: false });
  assert.equal(noCredit.features.crediario, false);
  assert.equal(noCredit.features.boletosAsaas, false);
  assert.equal(noCredit.features.renegociacao, false);
  assert.equal(noCredit.features.serasa, false);
  assert.equal(noCredit.planPreset, 'CUSTOM');

  // boletosAsaas=false desliga serasa mas preserva crediario e renegociacao
  const noAsaas = normalizeAndValidateCompanyFeatures({ boletosAsaas: false });
  assert.equal(noAsaas.features.boletosAsaas, false);
  assert.equal(noAsaas.features.serasa, false);
  assert.equal(noAsaas.features.crediario, true);
  assert.equal(noAsaas.features.renegociacao, true);

  // frotaVeiculos=false desliga checklistFrota; radarEventosIa=false desliga prospectosRoi
  const cascades = normalizeAndValidateCompanyFeatures({
    frotaVeiculos: false,
    radarEventosIa: false,
  });
  assert.equal(cascades.features.checklistFrota, false);
  assert.equal(cascades.features.prospectosRoi, false);

  // Apenas 1 forma de pagamento -> pagamentoMisto automaticamente desligado
  const singlePayment = normalizeAndValidateCompanyFeatures({
    pagamentoDinheiro: true,
    pagamentoPix: false,
    pagamentoDebito: false,
    pagamentoCredito: false,
    crediario: false,
    pagamentoMisto: true,
  });
  assert.equal(singlePayment.features.pagamentoMisto, false);

  // Bloqueio 400 quando nenhuma forma de pagamento está ativa
  assert.throws(
    () =>
      normalizeAndValidateCompanyFeatures({
        pagamentoDinheiro: false,
        pagamentoPix: false,
        pagamentoDebito: false,
        pagamentoCredito: false,
        crediario: false,
      }),
    (err: unknown) =>
      err instanceof CompanyFeaturesValidationError &&
      err.status === 400 &&
      err.code === 'PAYMENT_METHOD_REQUIRED'
  );

  // Bloqueio 400 quando rotasLotes=true sem estoqueVirgem nem rebolo
  assert.throws(
    () =>
      normalizeAndValidateCompanyFeatures({
        rotasLotes: true,
        estoqueVirgem: false,
        rebolo: false,
      }),
    (err: unknown) =>
      err instanceof CompanyFeaturesValidationError &&
      err.status === 400 &&
      err.code === 'BOOK_CYCLE_REQUIRED'
  );
});

test('2. SuperAdmin/Owner endpoints: catálogo, criação SOLO_SELLER, validação 400 e impactedActiveUsersCount', async () => {
  const superAdmin = await createTestSuperAdmin();

  await withServer(async (baseUrl) => {
    // 2.1 Catálogo em /api/superadmin/feature-catalog e /api/owner/feature-catalog
    const catSuperRes = await fetch(`${baseUrl}/api/superadmin/feature-catalog`, {
      headers: { Authorization: `Bearer ${superAdmin.token}` },
    });
    assert.equal(catSuperRes.status, 200);
    const catSuperBody: any = await catSuperRes.json();
    assert.equal(catSuperBody.totalFeatures, 32);

    const catOwnerRes = await fetch(`${baseUrl}/api/owner/feature-catalog`, {
      headers: { Authorization: `Bearer ${superAdmin.token}` },
    });
    assert.equal(catOwnerRes.status, 200);
    const catOwnerBody: any = await catOwnerRes.json();
    assert.equal(catOwnerBody.totalFeatures, 32);

    // 2.2 Step-up para usar /api/owner/companies
    const stepUpRes = await fetch(`${baseUrl}/api/owner/auth/step-up`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${superAdmin.token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ password: superAdmin.password, reason: 'Teste Etapa 59' }),
    });
    assert.equal(stepUpRes.status, 200);
    const stepUpBody: any = await stepUpRes.json();
    const stepUpToken = stepUpBody.stepUpToken;
    assert.ok(stepUpToken);

    // 2.3 Criação via /api/owner/companies com preset SOLO_SELLER
    const createOwnerRes = await fetch(`${baseUrl}/api/owner/companies`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${superAdmin.token}`,
        'X-Step-Up-Token': stepUpToken,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        name: `Solo Owner ${randomUUID().slice(0, 6)}`,
        classification: 'TEST_DEMO',
        planPreset: 'SOLO_SELLER',
      }),
    });
    assert.equal(createOwnerRes.status, 201);
    const createdOwnerCompany: any = await createOwnerRes.json();
    createdCompanyIds.push(createdOwnerCompany.id);
    assert.equal(createdOwnerCompany.planPreset, 'SOLO_SELLER');
    assert.equal(createdOwnerCompany.soloMode, true);
    assert.equal(createdOwnerCompany.companyFeatures.rebolo, false);
    assert.equal(createdOwnerCompany.companyFeatures.boletosAsaas, true);

    // 2.4 Rejeição 400 ao tentar desligar todas as formas de pagamento via /api/superadmin/companies/:id
    const badUpdateRes = await fetch(`${baseUrl}/api/superadmin/companies/${createdOwnerCompany.id}`, {
      method: 'PUT',
      headers: {
        Authorization: `Bearer ${superAdmin.token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        featureFlags: {
          pagamentoDinheiro: false,
          pagamentoPix: false,
          pagamentoDebito: false,
          pagamentoCredito: false,
          crediario: false,
        },
      }),
    });
    assert.equal(badUpdateRes.status, 400);
    const badUpdateBody: any = await badUpdateRes.json();
    assert.equal(badUpdateBody.code, 'PAYMENT_METHOD_REQUIRED');

    // 2.5 impactedActiveUsersCount ao desativar funcionariosEquipes em empresa que tem vendedor ativo
    const sellerHash = await bcrypt.hash('Seller59!', 6);
    const seller = await prisma.user.create({
      data: {
        name: 'Vendedor Impactado',
        email: `seller_imp_${randomUUID().slice(0, 6)}@test.local`,
        password: sellerHash,
        role: 'SELLER',
        companyId: createdOwnerCompany.id,
        active: true,
      },
    });
    createdUserIds.push(seller.id);

    const editOwnerRes = await fetch(`${baseUrl}/api/owner/companies/${createdOwnerCompany.id}`, {
      method: 'PUT',
      headers: {
        Authorization: `Bearer ${superAdmin.token}`,
        'X-Step-Up-Token': stepUpToken,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        featureFlags: {
          funcionariosEquipes: false,
          pagamentoPix: true,
        },
      }),
    });
    assert.equal(editOwnerRes.status, 200);
    const editOwnerBody: any = await editOwnerRes.json();
    assert.equal(editOwnerBody.soloMode, true);
    assert.equal(editOwnerBody.impactedActiveUsersCount, 1);
  });
});

test('3. Login, /api/auth/session, /api/company/features e bloqueio de perfil desabilitado', async () => {
  const suffix = randomUUID().slice(0, 8);
  const pass = 'Pass59!';
  const hash = await bcrypt.hash(pass, 6);

  const soloFeatures = normalizeAndValidateCompanyFeatures(undefined, 'SOLO_SELLER');
  const soloCompany = await prisma.company.create({
    data: {
      name: `Solo Auth ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
      planPreset: soloFeatures.planPreset,
      featureFlags: soloFeatures.features as any,
    },
  });
  createdCompanyIds.push(soloCompany.id);

  const baseCpf = String(Math.floor(10000000000 + Math.random() * 80000000000));
  const adminCpf = `${baseCpf.slice(0, 9)}01`;
  const photoCpf = `${baseCpf.slice(0, 9)}02`;
  const sellerCpf = `${baseCpf.slice(0, 9)}03`;

  const adminUser = await prisma.user.create({
    data: {
      name: 'Admin Solo',
      cpf: adminCpf,
      email: `admin_solo_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: soloCompany.id,
      active: true,
    },
  });
  const photoUser = await prisma.user.create({
    data: {
      name: 'Fotografo Bloqueado',
      cpf: photoCpf,
      email: `photo_solo_${suffix}@test.local`,
      password: hash,
      role: 'PHOTOGRAPHER',
      companyId: soloCompany.id,
      active: true,
    },
  });
  const sellerUser = await prisma.user.create({
    data: {
      name: 'Vendedor Bloqueado',
      cpf: sellerCpf,
      email: `seller_solo_${suffix}@test.local`,
      password: hash,
      role: 'SELLER',
      companyId: soloCompany.id,
      active: true,
    },
  });
  createdUserIds.push(adminUser.id, photoUser.id, sellerUser.id);

  await withServer(async (baseUrl) => {
    // Fotógrafo bloqueado no login
    const photoLoginRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: photoCpf, password: pass }),
    });
    assert.equal(photoLoginRes.status, 403);
    const photoLoginBody: any = await photoLoginRes.json();
    assert.equal(photoLoginBody.code, 'FEATURE_DISABLED');

    // Vendedor bloqueado no login quando funcionariosEquipes=false
    const sellerLoginRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: sellerCpf, password: pass }),
    });
    assert.equal(sellerLoginRes.status, 403);
    const sellerLoginBody: any = await sellerLoginRes.json();
    assert.equal(sellerLoginBody.code, 'FEATURE_DISABLED');
    assert.equal(sellerLoginBody.feature, 'funcionariosEquipes');

    // Admin faz login normalmente e recebe planPreset + companyFeatures + soloMode
    const adminLoginRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: adminCpf, password: pass }),
    });
    assert.equal(adminLoginRes.status, 200);
    const adminLoginBody: any = await adminLoginRes.json();
    assert.equal(adminLoginBody.planPreset, 'SOLO_SELLER');
    assert.equal(adminLoginBody.soloMode, true);
    assert.equal(adminLoginBody.companyFeatures.boletosAsaas, true);
    assert.equal(adminLoginBody.companyFeatures.frotaVeiculos, false);

    // GET /api/auth/session retorna as mesmas flags
    const sessionRes = await fetch(`${baseUrl}/api/auth/session`, {
      headers: { Authorization: `Bearer ${adminLoginBody.token}` },
    });
    assert.equal(sessionRes.status, 200);
    const sessionBody: any = await sessionRes.json();
    assert.equal(sessionBody.planPreset, 'SOLO_SELLER');
    assert.equal(sessionBody.soloMode, true);
    assert.equal(sessionBody.companyFeatures.radarEventosIa, false);

    // GET /api/company/features retorna o payload canônico
    const featRes = await fetch(`${baseUrl}/api/company/features`, {
      headers: { Authorization: `Bearer ${adminLoginBody.token}` },
    });
    assert.equal(featRes.status, 200);
    const featBody: any = await featRes.json();
    assert.equal(featBody.companyId, soloCompany.id);
    assert.equal(featBody.planPreset, 'SOLO_SELLER');
    assert.equal(featBody.soloMode, true);
    assert.equal(featBody.totalCount, 32);
  });
});

test('4. Enforcement multi-tenant real (403 FEATURE_DISABLED) + fluxo operacional Modo Solo + cron de frota', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test59!', 6);

  // Empresa A: FULL legada (featureFlags = null)
  const fullCompany = await prisma.company.create({
    data: {
      name: `Full Legacy ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
    },
  });
  // Empresa B: Custom Solo sem frota, sem IA, sem equipe, sem capas, sem crédito, sem boletosAsaas
  const customSolo = normalizeAndValidateCompanyFeatures({
    funcionariosEquipes: false,
    frotaVeiculos: false,
    radarEventosIa: false,
    estoqueCapas: false,
    pagamentoCredito: false,
    boletosAsaas: false,
    pagamentoPix: true,
    pagamentoDinheiro: true,
    crediario: true,
  });
  const soloCompany = await prisma.company.create({
    data: {
      name: `Solo Restricted ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
      planPreset: customSolo.planPreset,
      featureFlags: customSolo.features as any,
    },
  });
  createdCompanyIds.push(fullCompany.id, soloCompany.id);

  const fullAdmin = await prisma.user.create({
    data: {
      name: 'Full Admin',
      email: `full_admin_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: fullCompany.id,
      active: true,
    },
  });
  const soloAdmin = await prisma.user.create({
    data: {
      name: 'Solo Admin',
      email: `solo_admin_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: soloCompany.id,
      active: true,
    },
  });
  createdUserIds.push(fullAdmin.id, soloAdmin.id);

  const fullToken = signToken({
    id: fullAdmin.id,
    role: 'ADMIN',
    companyId: fullCompany.id,
    name: fullAdmin.name,
  });
  const soloToken = signToken({
    id: soloAdmin.id,
    role: 'ADMIN',
    companyId: soloCompany.id,
    name: soloAdmin.name,
  });

  invalidateCompanyFeaturesCache(fullCompany.id);
  invalidateCompanyFeaturesCache(soloCompany.id);

  await withServer(async (baseUrl) => {
    // 4.1 Módulos desligados retornam 403 FEATURE_DISABLED para soloCompany
    const fleetBlocked = await fetch(`${baseUrl}/api/fleet`, {
      headers: { Authorization: `Bearer ${soloToken}` },
    });
    assert.equal(fleetBlocked.status, 403);
    assert.equal(((await fleetBlocked.json()) as any).code, 'FEATURE_DISABLED');

    const radarBlocked = await fetch(`${baseUrl}/api/events/search-config`, {
      headers: { Authorization: `Bearer ${soloToken}` },
    });
    assert.equal(radarBlocked.status, 403);
    assert.equal(((await radarBlocked.json()) as any).feature, 'radarEventosIa');

    const userCreateBlocked = await fetch(`${baseUrl}/api/users`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${soloToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ name: 'Novo', email: 'x@test.local', password: '123', role: 'SELLER' }),
    });
    assert.equal(userCreateBlocked.status, 403);
    assert.equal(((await userCreateBlocked.json()) as any).feature, 'funcionariosEquipes');

    const asaasBlocked = await fetch(`${baseUrl}/api/credit/asaas/config`, {
      headers: { Authorization: `Bearer ${soloToken}` },
    });
    assert.equal(asaasBlocked.status, 403);
    assert.equal(((await asaasBlocked.json()) as any).feature, 'boletosAsaas');

    const stockBlocked = await fetch(`${baseUrl}/api/stock/batch`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${soloToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ quantity: 10 }),
    });
    assert.equal(stockBlocked.status, 403);
    assert.equal(((await stockBlocked.json()) as any).feature, 'estoqueCapas');

    // 4.2 Mesmas rotas liberadas para fullCompany (legada FULL)
    const fleetAllowed = await fetch(`${baseUrl}/api/fleet`, {
      headers: { Authorization: `Bearer ${fullToken}` },
    });
    assert.equal(fleetAllowed.status, 200);

    const radarAllowed = await fetch(`${baseUrl}/api/events/search-config`, {
      headers: { Authorization: `Bearer ${fullToken}` },
    });
    assert.equal(radarAllowed.status, 200);

    // 4.3 Modo Solo cria ficha direta pronta para venda (POST /api/clients/direct)
    const directRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${soloToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        name: 'Cliente Direto Solo',
        phone1: '62999990001',
        city: 'Goiânia',
        state: 'GO',
      }),
    });
    assert.equal(directRes.status, 201);
    const directClient: any = await directRes.json();
    assert.equal(directClient.bookStatus, 'DISTRIBUTED');
    assert.equal(directClient.assignedSellerId, soloAdmin.id);

    // 4.4 Venda com método desligado (CREDIT_CARD) retorna 403 FEATURE_DISABLED
    const blockedSaleRes = await fetch(`${baseUrl}/api/sales`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${soloToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        clientId: directClient.id,
        value: 350,
        city: 'Goiânia',
        paymentMethod: 'CREDIT_CARD',
        productType: 'BOOK',
        hasCover: true,
      }),
    });
    assert.equal(blockedSaleRes.status, 403);
    const blockedSaleBody: any = await blockedSaleRes.json();
    assert.equal(blockedSaleBody.code, 'FEATURE_DISABLED');
    assert.equal(blockedSaleBody.feature, 'pagamentoCredito');

    // 4.5 Venda com PIX habilitado funciona no Modo Solo e NÃO desconta capa (estoqueCapas=false)
    const okSaleRes = await fetch(`${baseUrl}/api/sales`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${soloToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        clientId: directClient.id,
        value: 350,
        city: 'Goiânia',
        paymentMethod: 'PIX',
        productType: 'BOOK',
        hasCover: true,
        receiptUrl: 'https://example.test/receipt-solo.jpg',
      }),
    });
    assert.equal(okSaleRes.status, 201);
    const okSaleBody: any = await okSaleRes.json();
    assert.equal(okSaleBody.coverDeducted, false);
  });

  // 4.6 warrantyCron ignora carro da empresa sem frotaVeiculos e alerta carro da empresa FULL
  await prisma.car.create({
    data: {
      plate: `SOL-${suffix.slice(0, 4).toUpperCase()}`,
      model: 'Carro Solo Desativado',
      currentKm: 50000,
      nextOilChangeKm: 49500,
      status: 'AVAILABLE',
      companyId: soloCompany.id,
    },
  });
  await prisma.car.create({
    data: {
      plate: `FUL-${suffix.slice(0, 4).toUpperCase()}`,
      model: 'Carro Full Ativo',
      currentKm: 50000,
      nextOilChangeKm: 49500,
      status: 'AVAILABLE',
      companyId: fullCompany.id,
    },
  });

  await checkWarranties();

  const soloNotifs = await prisma.notification.count({ where: { companyId: soloCompany.id } });
  const fullNotifs = await prisma.notification.count({ where: { companyId: fullCompany.id } });
  assert.equal(soloNotifs, 0, 'Empresa com frotaVeiculos=false não deve receber alertas de óleo');
  assert.ok(fullNotifs >= 1, 'Empresa FULL deve receber alerta de óleo normalmente');
});
