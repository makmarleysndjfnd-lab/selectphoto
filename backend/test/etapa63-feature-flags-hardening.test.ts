import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import superadminRoutes from '../src/routes/superadmin';
import clientsRoutes from '../src/routes/clients';
import salesRoutes from '../src/routes/sales';
import usersRoutes from '../src/routes/users';
import {
  invalidateCompanyFeaturesCache,
  normalizeAndValidateCompanyFeatures,
} from '../src/services/companyFeaturesService';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa63_test_jwt_secret_99887766';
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
  app.use('/api/superadmin', superadminRoutes);
  app.use('/api/clients', clientsRoutes);
  app.use('/api/sales', salesRoutes);
  app.use('/api/users', usersRoutes);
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

after(async () => {
  try {
    for (const cid of createdCompanyIds) {
      await prisma.salePayment.deleteMany({ where: { sale: { companyId: cid } } });
      await prisma.sale.deleteMany({ where: { companyId: cid } });
      await prisma.clientTimeline.deleteMany({ where: { client: { companyId: cid } } });
      await prisma.child.deleteMany({ where: { client: { companyId: cid } } });
      await prisma.client.deleteMany({ where: { companyId: cid } });
      await prisma.team.deleteMany({ where: { companyId: cid } });
      await prisma.operationalAuditEvent.deleteMany({ where: { companyId: cid } });
    }
    if (createdUserIds.length > 0) {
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

test('1. support-login retorna planPreset, companyFeatures e soloMode da empresa alvo', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test63!', 6);

  const soloCfg = normalizeAndValidateCompanyFeatures(undefined, 'SOLO_SELLER');
  const targetCompany = await prisma.company.create({
    data: {
      name: `Target Solo ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
      planPreset: soloCfg.planPreset,
      featureFlags: soloCfg.features as any,
    },
  });
  const hqCompany = await prisma.company.create({
    data: {
      name: `HQ ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
    },
  });
  createdCompanyIds.push(targetCompany.id, hqCompany.id);

  const superAdmin = await prisma.user.create({
    data: {
      name: `Super ${suffix}`,
      email: `super_e63_${suffix}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      companyId: hqCompany.id,
      active: true,
    },
  });
  createdUserIds.push(superAdmin.id);

  const superToken = signToken({
    id: superAdmin.id,
    role: 'SUPER_ADMIN',
    companyId: hqCompany.id,
    name: superAdmin.name,
  });

  await withServer(async (baseUrl) => {
    const res = await fetch(`${baseUrl}/api/superadmin/companies/${targetCompany.id}/support-login`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${superToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ reason: 'Auditoria Etapa 63' }),
    });
    assert.equal(res.status, 200);
    const body: any = await res.json();
    assert.ok(body.token);
    assert.equal(body.planPreset, 'SOLO_SELLER');
    assert.equal(body.soloMode, true);
    assert.equal(body.companyFeatures.rebolo, false);
    assert.equal(body.companyFeatures.boletosAsaas, true);
    assert.equal(body.company.planPreset, 'SOLO_SELLER');
    assert.equal(body.company.soloMode, true);
  });
});

test('2. POST /api/clients/direct: rejeita teamId cross-tenant, bloqueia SELLER (403), valida geo e trata P2002 (409)', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test63!', 6);

  const compA = await prisma.company.create({
    data: { name: `Direct A ${suffix}`, status: 'ACTIVE', commercialStatus: 'ACTIVE', classification: 'TEST_DEMO' },
  });
  const compB = await prisma.company.create({
    data: { name: `Direct B ${suffix}`, status: 'ACTIVE', commercialStatus: 'ACTIVE', classification: 'TEST_DEMO' },
  });
  createdCompanyIds.push(compA.id, compB.id);

  const teamB = await prisma.team.create({
    data: { name: 'Equipe B', prefix: 'EQ-B', companyId: compB.id },
  });

  const adminA = await prisma.user.create({
    data: {
      name: 'Admin A',
      email: `admin_a_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: compA.id,
      active: true,
    },
  });
  const sellerA = await prisma.user.create({
    data: {
      name: 'Seller A',
      email: `seller_a_${suffix}@test.local`,
      password: hash,
      role: 'SELLER',
      companyId: compA.id,
      active: true,
    },
  });
  createdUserIds.push(adminA.id, sellerA.id);

  const adminToken = signToken({ id: adminA.id, role: 'ADMIN', companyId: compA.id, name: adminA.name });
  const sellerToken = signToken({ id: sellerA.id, role: 'SELLER', companyId: compA.id, name: sellerA.name });

  await withServer(async (baseUrl) => {
    // 2.1 SELLER bloqueado com 403
    const sellerRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${sellerToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Tentativa Vendedor' }),
    });
    assert.equal(sellerRes.status, 403);
    assert.equal(((await sellerRes.json()) as any).code, 'DIRECT_CLIENT_ADMIN_ONLY');

    // 2.2 teamId de outra empresa rejeitado com 400
    const crossTeamRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Cliente Cross Team', teamId: teamB.id }),
    });
    assert.equal(crossTeamRes.status, 400);
    assert.equal(((await crossTeamRes.json()) as any).code, 'INVALID_TEAM_SCOPE');

    // 2.3 latitude / geocoded inválidos retornam 400
    const badGeoRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Cliente Bad Geo', latitude: 'abc', geocoded: 'yes' }),
    });
    assert.equal(badGeoRes.status, 400);

    // 2.4 Criação válida + colisão P2002 retornando 409 Conflict
    const fixedUuid = randomUUID();
    const okRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: 'Cliente Direto Valido',
        uuid: fixedUuid,
        latitude: -16.6869,
        longitude: -49.2648,
        geocoded: true,
      }),
    });
    assert.equal(okRes.status, 201);

    const dupRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Cliente Duplicado', uuid: fixedUuid }),
    });
    assert.equal(dupRes.status, 409);
    assert.equal(((await dupRes.json()) as any).code, 'CLIENT_ALREADY_EXISTS');
  });
});

test('3. PUT /api/sales/:id bloqueia troca para método desligado + assign-seller/batch-assign/move/users bloqueados quando módulos off', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test63!', 6);

  const restrictedCfg = normalizeAndValidateCompanyFeatures({
    funcionariosEquipes: false,
    rotasLotes: false,
    pagamentoPix: true,
    pagamentoDinheiro: true,
    pagamentoCredito: false,
    pagamentoDebito: false,
    crediario: false,
    estoqueCapas: false,
  });

  const company = await prisma.company.create({
    data: {
      name: `Hardening Co ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'TEST_DEMO',
      planPreset: restrictedCfg.planPreset,
      featureFlags: restrictedCfg.features as any,
    },
  });
  createdCompanyIds.push(company.id);

  const admin = await prisma.user.create({
    data: {
      name: 'Admin Hardening',
      email: `admin_h_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(admin.id);

  invalidateCompanyFeaturesCache(company.id);

  const token = signToken({ id: admin.id, role: 'ADMIN', companyId: company.id, name: admin.name });

  await withServer(async (baseUrl) => {
    // Cria ficha direta e venda em PIX
    const cRes = await fetch(`${baseUrl}/api/clients/direct`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Cliente Venda Edit', city: 'Goiânia' }),
    });
    assert.equal(cRes.status, 201);
    const client: any = await cRes.json();

    const sRes = await fetch(`${baseUrl}/api/sales`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        clientId: client.id,
        value: 200,
        city: 'Goiânia',
        paymentMethod: 'PIX',
        productType: 'BOOK',
        receiptUrl: 'https://example.test/pix-63.jpg',
      }),
    });
    assert.equal(sRes.status, 201);
    const sale: any = await sRes.json();

    // 3.1 PUT /api/sales/:id tentando trocar PIX -> CREDIT_CARD (desligado) deve retornar 403 FEATURE_DISABLED
    const editBlocked = await fetch(`${baseUrl}/api/sales/${sale.id}`, {
      method: 'PUT',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ paymentMethod: 'CREDIT_CARD' }),
    });
    assert.equal(editBlocked.status, 403);
    const editBlockedBody: any = await editBlocked.json();
    assert.equal(editBlockedBody.code, 'FEATURE_DISABLED');
    assert.equal(editBlockedBody.feature, 'pagamentoCredito');

    // Troca para CASH (habilitado) deve retornar 200
    const editOk = await fetch(`${baseUrl}/api/sales/${sale.id}`, {
      method: 'PUT',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ paymentMethod: 'CASH' }),
    });
    assert.equal(editOk.status, 200);

    // 3.2 assign-seller, batch-assign, batch/assign-seller, move retornam 403 FEATURE_DISABLED (rotasLotes=false)
    for (const reqSpec of [
      { method: 'POST', path: '/api/clients/assign-seller', body: { clientId: client.id, sellerId: admin.id } },
      { method: 'PATCH', path: '/api/clients/batch-assign', body: { clientIds: [client.id], assignedSellerId: admin.id } },
      { method: 'POST', path: '/api/clients/batch-assign', body: { clientIds: [client.id], assignedSellerId: admin.id } },
      { method: 'POST', path: '/api/clients/batch/assign-seller', body: { clientIds: [client.id], assignedSellerId: admin.id } },
      { method: 'POST', path: `/api/clients/${client.id}/move`, body: { targetSellerId: admin.id } },
    ]) {
      const r = await fetch(`${baseUrl}${reqSpec.path}`, {
        method: reqSpec.method,
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(reqSpec.body),
      });
      assert.equal(r.status, 403, `${reqSpec.method} ${reqSpec.path} deve retornar 403`);
      const rb: any = await r.json();
      assert.equal(rb.code, 'FEATURE_DISABLED');
      assert.equal(rb.feature, 'rotasLotes');
    }

    // 3.3 GET /api/users/ retorna 403 FEATURE_DISABLED quando funcionariosEquipes=false
    const usersBlocked = await fetch(`${baseUrl}/api/users`, {
      headers: { Authorization: `Bearer ${token}` },
    });
    assert.equal(usersBlocked.status, 403);
    const ub: any = await usersBlocked.json();
    assert.equal(ub.code, 'FEATURE_DISABLED');
    assert.equal(ub.feature, 'funcionariosEquipes');
  });
});
