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
import superadminRoutes from '../src/routes/superadmin';
import ownerRoutes from '../src/routes/owner';
import companyOperationalConfigRoutes from '../src/routes/companyOperationalConfig';
import booksRoutes from '../src/routes/books';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa66_test_jwt_secret_12345678';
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
  app.use('/api/superadmin', superadminRoutes);
  app.use('/api/owner', ownerRoutes);
  app.use('/api/company', companyOperationalConfigRoutes);
  app.use('/api/books', booksRoutes);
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
      await prisma.clientTimeline.deleteMany({ where: { client: { companyId: cid } } });
      await prisma.client.deleteMany({ where: { companyId: cid } });
      await prisma.bookBatch.deleteMany({ where: { companyId: cid } });
      await prisma.companyOperationalConfig.deleteMany({ where: { companyId: cid } });
      await prisma.companyPlatformRate.deleteMany({ where: { companyId: cid } });
      await prisma.contractAuditEvent.deleteMany({ where: { companyId: cid } });
      await prisma.operationalAuditEvent.deleteMany({ where: { companyId: cid } });
    }
    if (createdUserIds.length > 0) {
      await prisma.stepUpSession.deleteMany({ where: { userId: { in: createdUserIds } } });
      await prisma.ownerCapability.deleteMany({ where: { userId: { in: createdUserIds } } });
      await prisma.contractAuditEvent.deleteMany({ where: { authorUserId: { in: createdUserIds } } });
      await prisma.operationalAuditEvent.deleteMany({ where: { authorUserId: { in: createdUserIds } } });
      await prisma.user.deleteMany({ where: { id: { in: createdUserIds } } });
    }
    if (createdCompanyIds.length > 0) {
      await prisma.user.deleteMany({ where: { companyId: { in: createdCompanyIds } } });
      await prisma.company.deleteMany({ where: { id: { in: createdCompanyIds } } });
    }
  } finally {
    await disconnectPrisma();
  }
});

test('1. SuperAdmin independente (companyId=null) autentica e exclui até empresa anteriormente vinculada sem ser apagado', async () => {
  const suffix = randomUUID().slice(0, 8);
  const superPass = 'Super66!';
  const superHash = await bcrypt.hash(superPass, 6);
  const superCpf = `9${Math.floor(1000000000 + Math.random() * 8999999999)}`;

  const linkedCompany = await prisma.company.create({
    data: {
      name: `Linked Co ${suffix}`,
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
      classification: 'OPERATIONAL',
    },
  });
  createdCompanyIds.push(linkedCompany.id);

  // Simula cenário legado: SUPER_ADMIN inicialmente vinculado à empresa
  const superUser = await prisma.user.create({
    data: {
      name: `SuperAdmin Independente ${suffix}`,
      cpf: superCpf,
      email: `super66_${suffix}@test.local`,
      password: superHash,
      role: 'SUPER_ADMIN',
      companyId: linkedCompany.id,
      active: true,
    },
  });
  createdUserIds.push(superUser.id);

  const superToken = signToken({
    id: superUser.id,
    role: 'SUPER_ADMIN',
    companyId: linkedCompany.id,
    name: superUser.name,
  });

  await withServer(async (baseUrl) => {
    // SuperAdmin exclui a empresa à qual estava vinculado
    const delRes = await fetch(`${baseUrl}/api/superadmin/companies/${linkedCompany.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${superToken}` },
    });
    assert.equal(delRes.status, 200);
    const delBody: any = await delRes.json();
    assert.equal(delBody.success, true);

    // Empresa foi apagada, mas SUPER_ADMIN permanece intacto com companyId = null
    const deletedCompany = await prisma.company.findUnique({ where: { id: linkedCompany.id } });
    assert.equal(deletedCompany, null);

    const survivingSuper = await prisma.user.findUnique({ where: { id: superUser.id } });
    assert.ok(survivingSuper, 'SUPER_ADMIN nunca pode ser apagado');
    assert.equal(survivingSuper.companyId, null, 'SUPER_ADMIN deve ficar com companyId = null');

    // Login posterior do SUPER_ADMIN com companyId = null funciona normalmente (por CPF e por e-mail)
    const loginRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: superCpf, password: superPass }),
    });
    assert.equal(loginRes.status, 200);
    const loginBody: any = await loginRes.json();
    assert.ok(loginBody.token);
    assert.equal(loginBody.user.companyId, null);

    // Sessão e listagem de empresas funcionam normalmente com companyId = null
    const listRes = await fetch(`${baseUrl}/api/superadmin/companies`, {
      headers: { Authorization: `Bearer ${loginBody.token}` },
    });
    assert.equal(listRes.status, 200);
  });
});

test('2. Prazo de alerta vermelho no lote: aceita desligado/null sem erro 1..365 e suprime isOverdueReturn', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Test66!', 6);

  const company = await prisma.company.create({
    data: { name: `Lot Deadline Co ${suffix}`, status: 'ACTIVE', commercialStatus: 'ACTIVE' },
  });
  createdCompanyIds.push(company.id);

  const admin = await prisma.user.create({
    data: {
      name: 'Admin Lote',
      email: `admin_lot_${suffix}@test.local`,
      password: hash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });
  createdUserIds.push(admin.id);

  const adminToken = signToken({
    id: admin.id,
    role: 'ADMIN',
    companyId: company.id,
    name: admin.name,
  });

  // Cria lote aberto há 40 dias com 1 ficha ativa
  const fortyDaysAgo = new Date(Date.now() - 40 * 24 * 3600 * 1000);
  const batch = await prisma.bookBatch.create({
    data: {
      name: `Lote Antigo ${suffix}`,
      city: 'Goiânia',
      status: 'RELEASED',
      date: fortyDaysAgo,
      photographerId: admin.id,
      companyId: company.id,
      totalProduced: 1,
    },
  });
  await prisma.client.create({
    data: {
      name: 'Cliente Lote Antigo',
      sequenceNumber: `SEQ66-${suffix}`,
      bookStatus: 'DISTRIBUTED',
      companyId: company.id,
      batchId: batch.id,
      assignedSellerId: admin.id,
    },
  });

  await withServer(async (baseUrl) => {
    // 2.1 Com padrão inicial (enabled=true, maxBatchReturnDays=15), lote de 40 dias dispara isOverdueReturn=true
    const beforeRes = await fetch(`${baseUrl}/api/books/batch`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(beforeRes.status, 200);
    const beforeBatches: any = await beforeRes.json();
    const targetBefore = beforeBatches.find((b: any) => b.id === batch.id);
    assert.equal(targetBefore.isOverdueReturn, true);
    assert.equal(targetBefore.maxBatchReturnDays, 15);

    // 2.2 Salvar com alerta DESATIVADO e prazo vazio (null) deve retornar 200 sem erro 1..365
    const disableRes = await fetch(`${baseUrl}/api/company/operational-config`, {
      method: 'PUT',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        batchReturnAlertEnabled: false,
        maxBatchReturnDays: null,
      }),
    });
    assert.equal(disableRes.status, 200);
    const disableBody: any = await disableRes.json();
    assert.equal(disableBody.batchReturnAlertEnabled, false);
    assert.equal(disableBody.maxBatchReturnDays, null);

    // 2.3 Lote de 40 dias NÃO dispara mais isOverdueReturn quando alerta está desligado/null
    const afterRes = await fetch(`${baseUrl}/api/books/batch`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(afterRes.status, 200);
    const afterBatches: any = await afterRes.json();
    const targetAfter = afterBatches.find((b: any) => b.id === batch.id);
    assert.equal(targetAfter.isOverdueReturn, false);
    assert.equal(targetAfter.batchReturnAlertEnabled, false);
    assert.equal(targetAfter.maxBatchReturnDays, null);

    // 2.4 Quando informado valor fora do intervalo 1..365, continua rejeitando com 400
    const badRes = await fetch(`${baseUrl}/api/company/operational-config`, {
      method: 'PUT',
      headers: { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        batchReturnAlertEnabled: true,
        maxBatchReturnDays: 400,
      }),
    });
    assert.equal(badRes.status, 400);
  });
});

test('3. Criação de empresa já cadastrando Admin inicial + login imediato (CPF e e-mail) + CRUD completo de admins', async () => {
  const suffix = randomUUID().slice(0, 8);
  const hash = await bcrypt.hash('Super66!', 6);

  const superUser = await prisma.user.create({
    data: {
      name: `Super CRUD ${suffix}`,
      email: `super_crud_${suffix}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      companyId: null,
      active: true,
    },
  });
  createdUserIds.push(superUser.id);
  const superToken = signToken({
    id: superUser.id,
    role: 'SUPER_ADMIN',
    companyId: null,
    name: superUser.name,
  });

  const adminCpf = `7${Math.floor(1000000000 + Math.random() * 8999999999)}`;
  const adminEmail = `admin_init_${suffix}@empresa.local`;
  const adminPass = 'Admin66!';

  await withServer(async (baseUrl) => {
    // 3.1 Criar empresa com Admin inicial atomicamente
    const createRes = await fetch(`${baseUrl}/api/superadmin/companies`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${superToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: `Empresa Nova Admin ${suffix}`,
        classification: 'TEST_DEMO',
        adminName: 'João Administrador',
        adminCpf,
        adminEmail,
        adminPassword: adminPass,
      }),
    });
    assert.equal(createRes.status, 201);
    const createdComp: any = await createRes.json();
    createdCompanyIds.push(createdComp.id);
    assert.ok(createdComp.initialAdmin);
    assert.equal(createdComp.initialAdmin.name, 'João Administrador');
    assert.equal(createdComp.initialAdmin.cpf, adminCpf);
    assert.equal(createdComp.initialAdmin.email, adminEmail);
    assert.equal((createdComp.initialAdmin as any).password, undefined);
    assert.equal(createdComp.primaryAdminName, 'João Administrador');
    assert.equal(createdComp.adminsCount, 1);

    // 3.2 Login imediato do novo Admin por CPF e também por E-mail
    const loginCpfRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: adminCpf, password: adminPass }),
    });
    assert.equal(loginCpfRes.status, 200);

    const loginEmailRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: adminEmail, password: adminPass }),
    });
    assert.equal(loginEmailRes.status, 200);

    // 3.3 Listar admins da empresa
    const listAdminsRes = await fetch(`${baseUrl}/api/superadmin/companies/${createdComp.id}/admins`, {
      headers: { Authorization: `Bearer ${superToken}` },
    });
    assert.equal(listAdminsRes.status, 200);
    const adminsList: any = await listAdminsRes.json();
    assert.equal(adminsList.length, 1);
    assert.equal(adminsList[0].name, 'João Administrador');

    // 3.4 Incluir segundo admin via POST .../admins
    const secondCpf = `8${Math.floor(1000000000 + Math.random() * 8999999999)}`;
    const addAdminRes = await fetch(`${baseUrl}/api/superadmin/companies/${createdComp.id}/admins`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${superToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        name: 'Maria Gerente',
        cpf: secondCpf,
        email: `maria_${suffix}@empresa.local`,
        password: 'Maria66!',
      }),
    });
    assert.equal(addAdminRes.status, 201);
    const secondAdmin: any = await addAdminRes.json();

    // 3.5 Editar nome e senha do primeiro admin via PUT .../admins/:userId
    const editRes = await fetch(
      `${baseUrl}/api/superadmin/companies/${createdComp.id}/admins/${createdComp.initialAdmin.id}`,
      {
        method: 'PUT',
        headers: { Authorization: `Bearer ${superToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          name: 'João Renomeado Oficial',
          password: 'NovaSenha66!',
        }),
      }
    );
    assert.equal(editRes.status, 200);
    const editedAdmin: any = await editRes.json();
    assert.equal(editedAdmin.name, 'João Renomeado Oficial');

    // Senha antiga falha, senha nova autentica
    const oldPassRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: adminCpf, password: adminPass }),
    });
    assert.equal(oldPassRes.status, 401);

    const newPassRes = await fetch(`${baseUrl}/api/auth/login`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ cpf: adminCpf, password: 'NovaSenha66!' }),
    });
    assert.equal(newPassRes.status, 200);

    // 3.6 Excluir segundo admin via DELETE .../admins/:userId
    const delAdminRes = await fetch(
      `${baseUrl}/api/superadmin/companies/${createdComp.id}/admins/${secondAdmin.id}`,
      {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${superToken}` },
      }
    );
    assert.equal(delAdminRes.status, 200);
    const delAdminBody: any = await delAdminRes.json();
    assert.equal(delAdminBody.success, true);
    assert.equal(delAdminBody.deleted, true);
  });
});
