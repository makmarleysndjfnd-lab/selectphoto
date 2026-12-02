import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import ownerRoutes from '../src/routes/owner';
import ownerSupportRoutes from '../src/routes/ownerSupport';
import superadminRoutes from '../src/routes/superadmin';
import { centralErrorHandler } from '../src/middleware/securityMiddleware';
import {
  GEMINI_PING_TIMEOUT_MS,
  testCompanyGeminiConnection,
} from '../src/services/companyApiKeyService';
import {
  sanitizeContinuitySourceLabel,
  recordDisasterRecoveryLog,
} from '../src/services/continuityAuditService';
import { setGeminiClientOverrideForTests } from '../src/services/geminiModelService';
import { PROJECT_COMPANY_ID } from '../src/constants/companyClassification';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa40b_test_jwt_secret_99887766';
process.env.INTEGRATION_MASTER_KEY =
  process.env.INTEGRATION_MASTER_KEY ||
  'lumora_disposable_master_key_64hex_0123456789abcdef0123456789abcdef';
process.env.EXTERNAL_SERVICES_DISABLED = 'true';

const createdCompanyIds: string[] = [];
const createdUserIds: string[] = [];
const createdAuditIds: string[] = [];
const createdDrLogIds: string[] = [];

function signUserToken(user: {
  id: string;
  role: string;
  companyId: string | null;
  name: string;
}) {
  return jwt.sign(
    {
      id: user.id,
      role: user.role,
      companyId: user.companyId,
      name: user.name,
    },
    process.env.JWT_SECRET!,
    { expiresIn: '2h' }
  );
}

function createTestApp() {
  const app = express();
  app.use(express.json());
  app.use('/api/owner', ownerRoutes);
  app.use('/api/owner/support', ownerSupportRoutes);
  app.use('/api/owner', ownerSupportRoutes);
  app.use('/api/superadmin', superadminRoutes);
  app.use(centralErrorHandler);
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

async function apiJson(
  baseUrl: string,
  urlPath: string,
  options: {
    method?: string;
    token?: string;
    stepUpToken?: string;
    body?: any;
  } = {}
) {
  const headers: Record<string, string> = {
    'Content-Type': 'application/json',
  };
  if (options.token) headers.Authorization = `Bearer ${options.token}`;
  if (options.stepUpToken) headers['X-Step-Up-Token'] = options.stepUpToken;

  const res = await fetch(`${baseUrl}${urlPath}`, {
    method: options.method || 'GET',
    headers,
    ...(options.body !== undefined ? { body: JSON.stringify(options.body) } : {}),
  });
  const text = await res.text();
  let json: any = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = { raw: text };
  }
  return { status: res.status, json };
}

async function seedSuperAdmin(suffix: string) {
  const passwordPlain = `OwnerStepUp_${suffix}!`;
  const hash = await bcrypt.hash(passwordPlain, 6);
  const superAdmin = await prisma.user.create({
    data: {
      name: `SuperAdmin E40B ${suffix}`,
      email: `super_e40b_${suffix}_${randomUUID().slice(0, 6)}@test.local`,
      password: hash,
      role: 'SUPER_ADMIN',
      active: true,
    },
  });
  createdUserIds.push(superAdmin.id);

  for (const cap of [
    'CONTRACT_MANAGEMENT',
    'PLATFORM_FINANCE',
    'INTEGRATION_CONFIG',
    'TECHNICAL_SUPPORT',
  ]) {
    await prisma.ownerCapability.create({
      data: {
        userId: superAdmin.id,
        capability: cap,
      },
    });
  }

  return {
    superAdmin,
    passwordPlain,
    token: signUserToken({
      id: superAdmin.id,
      role: superAdmin.role,
      companyId: null,
      name: superAdmin.name,
    }),
  };
}

function randomCnpj(): string {
  return `${Math.floor(10000000000000 + Math.random() * 89999999999999)}`.slice(
    0,
    14
  );
}

after(async () => {
  setGeminiClientOverrideForTests(null);

  if (createdDrLogIds.length > 0) {
    await prisma.disasterRecoveryAuditLog.deleteMany({
      where: { id: { in: createdDrLogIds } },
    });
  }

  if (createdAuditIds.length > 0) {
    await prisma.operationalAuditEvent.deleteMany({
      where: { id: { in: createdAuditIds } },
    });
  }

  for (const cid of createdCompanyIds) {
    const exists = await prisma.company.findUnique({ where: { id: cid } });
    if (!exists) continue;
    await prisma.contractAuditEvent.deleteMany({ where: { companyId: cid } });
    await prisma.companyPlatformRate.deleteMany({ where: { companyId: cid } });
    await prisma.apiUsageLog.deleteMany({ where: { companyId: cid } });
    await prisma.companyIntegration.deleteMany({ where: { companyId: cid } });
    await prisma.creditPayment.deleteMany({ where: { companyId: cid } });
    await prisma.asaasCharge.deleteMany({ where: { companyId: cid } });
    await prisma.creditAgreement.deleteMany({ where: { companyId: cid } });
    await prisma.saleAdjustment.deleteMany({ where: { companyId: cid } });
    await prisma.sale.deleteMany({ where: { companyId: cid } });
    await prisma.client.deleteMany({ where: { companyId: cid } });
    await prisma.bookBatch.deleteMany({ where: { companyId: cid } });
    await prisma.user.deleteMany({ where: { companyId: cid } });
    await prisma.team.deleteMany({ where: { companyId: cid } });
    await prisma.company.deleteMany({ where: { id: cid } });
  }

  if (createdUserIds.length > 0) {
    await prisma.ownerCapability.deleteMany({
      where: { userId: { in: createdUserIds } },
    });
    await prisma.contractAuditEvent.deleteMany({
      where: { authorUserId: { in: createdUserIds } },
    });
    await prisma.operationalAuditEvent.deleteMany({
      where: { authorUserId: { in: createdUserIds } },
    });
    await prisma.user.deleteMany({
      where: { id: { in: createdUserIds } },
    });
  }

  await disconnectPrisma();
});

test('1. Expurgo transacional seguro de empresa TEST_DEMO com massa completa em tabelas-filhas + Step-Up Auth + preservacao de irma e SuperAdmin', async () => {
  const suffix = randomUUID().slice(0, 6);
  const { superAdmin, passwordPlain, token: saToken } = await seedSuperAdmin(
    `purge_${suffix}`
  );

  await withServer(async (baseUrl) => {
    // Cria empresa irma OPERATIONAL que deve permanecer 100% intacta
    const opCompany = await prisma.company.create({
      data: {
        name: `Studio Operacional Real ${suffix}`,
        tradeName: `Studio Real ${suffix}`,
        cnpj: randomCnpj(),
        status: 'ACTIVE',
        commercialStatus: 'ACTIVE',
        classification: 'OPERATIONAL',
      },
    });
    createdCompanyIds.push(opCompany.id);

    const siblingUser = await prisma.user.create({
      data: {
        name: `Admin Irmao ${suffix}`,
        email: `admin_op_${suffix}@test.local`,
        password: 'hash',
        role: 'COMPANY_ADMIN',
        companyId: opCompany.id,
      },
    });
    createdUserIds.push(siblingUser.id);

    // Otimiza step-up logo de inicio para criar empresa via POST /api/owner/companies com classification TEST_DEMO
    const stepUpRes = await apiJson(baseUrl, '/api/owner/auth/step-up', {
      method: 'POST',
      token: saToken,
      body: { password: passwordPlain },
    });
    assert.equal(stepUpRes.status, 200);
    const stepUpToken = stepUpRes.json?.stepUpToken;
    assert.ok(stepUpToken);

    const createDemoRes = await apiJson(baseUrl, '/api/owner/companies', {
      method: 'POST',
      token: saToken,
      stepUpToken,
      body: {
        name: `Empresa Sandbox Teste ${suffix}`,
        tradeName: `Sandbox Teste ${suffix}`,
        cnpj: randomCnpj(),
        classification: 'TEST_DEMO',
        initialRatePercentage: 0,
        initialRateReason:
          'Empresa ficticia Etapa 40B para validar expurgo transacional',
      },
    });
    assert.equal(createDemoRes.status, 201);
    const demoId = createDemoRes.json?.id;
    assert.ok(demoId);
    assert.equal(createDemoRes.json?.classification, 'TEST_DEMO');
    createdCompanyIds.push(demoId);

    // Popula tabelas nao-cascade associadas a empresa TEST_DEMO
    const team = await prisma.team.create({
      data: {
        name: `Equipe Demo ${suffix}`,
        prefix: `D40B${suffix.toUpperCase()}`,
        companyId: demoId,
      },
    });

    const hash = await bcrypt.hash('Demo1234!', 6);
    const demoSeller = await prisma.user.create({
      data: {
        name: `Vendedor Demo ${suffix}`,
        email: `seller_demo_${suffix}@test.local`,
        password: hash,
        role: 'SELLER',
        companyId: demoId,
        teamId: team.id,
      },
    });

    const batch = await prisma.bookBatch.create({
      data: {
        name: `Lote Demo ${suffix}`,
        photographerId: demoSeller.id,
        companyId: demoId,
        status: 'CREATED',
      },
    });

    const client = await prisma.client.create({
      data: {
        companyId: demoId,
        teamId: team.id,
        batchId: batch.id,
        photographerId: demoSeller.id,
        name: `Aluno Demo ${suffix}`,
        city: 'Goiania - GO',
        sequenceNumber: `D40-${suffix}`,
        bookStatus: 'SOLD',
      },
    });

    const sale = await prisma.sale.create({
      data: {
        companyId: demoId,
        sellerId: demoSeller.id,
        clientId: client.id,
        product: 'Book Demo 40B',
        value: 600,
        paymentMethod: 'CREDIT',
        city: 'Goiania - GO',
      },
    });

    // SaleAdjustment tem FK Restrict para User (createdBy) - garante ordem topologica antes de User!
    await prisma.saleAdjustment.create({
      data: {
        companyId: demoId,
        saleId: sale.id,
        type: 'PARTIAL_REFUND_DISCOUNT',
        amountCents: 5000,
        reason: 'Estorno parcial de teste 40B',
        createdById: demoSeller.id,
        createdByName: demoSeller.name,
      },
    });

    const agreement = await prisma.creditAgreement.create({
      data: {
        saleId: sale.id,
        clientId: client.id,
        sellerId: demoSeller.id,
        companyId: demoId,
        buyerName: `Responsavel Demo ${suffix}`,
        buyerCpf: '12345678909',
        street: 'Rua Teste',
        number: '10',
        neighborhood: 'Centro',
        city: 'Goiania',
        state: 'GO',
        totalSaleCents: 55000,
        downPaymentCents: 15000,
        financedPrincipalCents: 40000,
        remainingPrincipalCents: 40000,
        installmentsCount: 2,
        firstDueDate: new Date(Date.now() + 30 * 86400000),
      },
    });

    const installment = await prisma.creditInstallment.create({
      data: {
        agreementId: agreement.id,
        installmentNumber: 1,
        dueDate: new Date(Date.now() + 30 * 86400000),
        amountCents: 20000,
        principalCents: 20000,
      },
    });

    await prisma.creditPayment.create({
      data: {
        agreementId: agreement.id,
        companyId: demoId,
        amountCents: 20000,
        principalPaidCents: 20000,
        paymentMethod: 'PIX',
        receiverUserId: demoSeller.id,
      },
    });

    await prisma.asaasCharge.create({
      data: {
        companyId: demoId,
        agreementId: agreement.id,
        installmentId: installment.id,
        externalId: `pay_demo_40b_${suffix}`,
        customerExternalId: `cus_demo_40b_${suffix}`,
        billingType: 'BOLETO',
        nominalValueCents: 20000,
        dueDate: new Date(Date.now() + 30 * 86400000),
      },
    });

    // Tentativa sem Step-Up token deve ser recusada com HTTP 403 STEP_UP_AUTH_REQUIRED
    const noStepUpDelete = await apiJson(
      baseUrl,
      `/api/owner/companies/${demoId}`,
      {
        method: 'DELETE',
        token: saToken,
      }
    );
    assert.equal(noStepUpDelete.status, 403);
    assert.equal(noStepUpDelete.json?.error, 'STEP_UP_AUTH_REQUIRED');

    // Exclusao definitiva com Step-Up Token valido
    const purgeRes = await apiJson(
      baseUrl,
      `/api/owner/companies/${demoId}`,
      {
        method: 'DELETE',
        token: saToken,
        stepUpToken,
      }
    );
    assert.equal(purgeRes.status, 200);
    assert.equal(purgeRes.json?.success, true);

    // Confirma remocao integral sem residuos FKs
    assert.equal(
      await prisma.company.findUnique({ where: { id: demoId } }),
      null
    );
    assert.equal(
      await prisma.team.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.user.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.bookBatch.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.client.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.sale.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.saleAdjustment.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.creditAgreement.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.creditInstallment.count({ where: { agreementId: agreement.id } }),
      0
    );
    assert.equal(
      await prisma.creditPayment.count({ where: { companyId: demoId } }),
      0
    );
    assert.equal(
      await prisma.asaasCharge.count({ where: { companyId: demoId } }),
      0
    );

    // Confirma preservacao do SuperAdmin atuante e da empresa OPERATIONAL irma
    assert.ok(
      await prisma.user.findUnique({ where: { id: superAdmin.id } }),
      'SuperAdmin atuante deve permanecer preservado'
    );
    assert.ok(
      await prisma.company.findUnique({ where: { id: opCompany.id } }),
      'Empresa OPERATIONAL irma deve permanecer preservada'
    );
    assert.ok(
      await prisma.user.findUnique({ where: { id: siblingUser.id } }),
      'Usuario da empresa OPERATIONAL irma deve permanecer preservado'
    );

    // Confirma trilha de auditoria sanitizada com companyId nulificado apos expurgo
    const auditEvent = await prisma.operationalAuditEvent.findFirst({
      where: {
        action: 'TEST_DEMO_COMPANY_PURGED',
        authorUserId: superAdmin.id,
        entityId: demoId,
      },
      orderBy: { createdAt: 'desc' },
    });
    assert.ok(auditEvent, 'Evento TEST_DEMO_COMPANY_PURGED deve ser gravado');
    assert.equal(auditEvent.companyId, null);
    createdAuditIds.push(auditEvent.id);
  });
});

test('2. Bloqueio rigido de exclusao em OPERATIONAL e PROJECT_COMPANY_ID + Preview e Batch Purge TEST_DEMO', async () => {
  const suffix = randomUUID().slice(0, 6);
  const { passwordPlain, token: saToken } = await seedSuperAdmin(
    `guards_${suffix}`
  );

  await withServer(async (baseUrl) => {
    const stepUpRes = await apiJson(baseUrl, '/api/owner/auth/step-up', {
      method: 'POST',
      token: saToken,
      body: { password: passwordPlain },
    });
    assert.equal(stepUpRes.status, 200);
    const stepUpToken = stepUpRes.json?.stepUpToken;

    const demoA = await prisma.company.create({
      data: {
        name: `Demo Lote A ${suffix}`,
        cnpj: randomCnpj(),
        status: 'ACTIVE',
        commercialStatus: 'ACTIVE',
        classification: 'TEST_DEMO',
      },
    });
    createdCompanyIds.push(demoA.id);

    const demoB = await prisma.company.create({
      data: {
        name: `Demo Lote B ${suffix}`,
        cnpj: randomCnpj(),
        status: 'ACTIVE',
        commercialStatus: 'ACTIVE',
        classification: 'TEST_DEMO',
      },
    });
    createdCompanyIds.push(demoB.id);

    const legacyOp = await prisma.company.create({
      data: {
        name: `Empresa Teste Legada E40B ${suffix}`,
        cnpj: randomCnpj(),
        status: 'ACTIVE',
        commercialStatus: 'ACTIVE',
        classification: 'OPERATIONAL',
      },
    });
    createdCompanyIds.push(legacyOp.id);

    const realOp = await prisma.company.create({
      data: {
        name: `Studio Lumora Oficial ${suffix}`,
        cnpj: randomCnpj(),
        status: 'ACTIVE',
        commercialStatus: 'ACTIVE',
        classification: 'OPERATIONAL',
      },
    });
    createdCompanyIds.push(realOp.id);

    // Usuario na demoA para validar contagem no cleanup-preview
    const demoUser = await prisma.user.create({
      data: {
        name: `User DemoA ${suffix}`,
        email: `u_demoa_${suffix}@test.local`,
        password: 'hash',
        role: 'SELLER',
        companyId: demoA.id,
      },
    });
    createdUserIds.push(demoUser.id);

    // Tentativa de excluir empresa OPERATIONAL retorna 400
    const deleteOpRes = await apiJson(
      baseUrl,
      `/api/owner/companies/${realOp.id}`,
      {
        method: 'DELETE',
        token: saToken,
        stepUpToken,
      }
    );
    assert.equal(deleteOpRes.status, 400);
    assert.equal(deleteOpRes.json?.error, 'ONLY_TEST_DEMO_PURGE_ALLOWED');

    // Tentativa de excluir PROJECT_COMPANY_ID retorna 403
    const deleteProjRes = await apiJson(
      baseUrl,
      `/api/owner/companies/${PROJECT_COMPANY_ID}`,
      {
        method: 'DELETE',
        token: saToken,
        stepUpToken,
      }
    );
    assert.equal(deleteProjRes.status, 403);
    assert.equal(deleteProjRes.json?.error, 'PROTECTED_PROJECT_COMPANY');

    // Cleanup preview separa TEST_DEMO pronto para expurgo vs OPERATIONAL legado com nome de teste
    const previewRes = await apiJson(
      baseUrl,
      '/api/owner/companies/test-demo/cleanup-preview',
      { token: saToken }
    );
    assert.equal(previewRes.status, 200);
    const readyList = (previewRes.json?.readyToPurge || []) as any[];
    const legacyList = (previewRes.json?.legacyOperationalCandidates || []) as any[];

    const readyA = readyList.find((c) => c.id === demoA.id);
    assert.ok(readyA, 'demoA deve estar em readyToPurge');
    assert.equal(readyA.counts?.users, 1);
    assert.ok(readyList.some((c) => c.id === demoB.id), 'demoB deve estar em readyToPurge');
    assert.ok(
      !readyList.some((c) => c.id === legacyOp.id || c.id === realOp.id || c.id === PROJECT_COMPANY_ID),
      'Empresas OPERATIONAL e do projeto nunca entram em readyToPurge'
    );
    assert.ok(
      legacyList.some((c) => c.id === legacyOp.id),
      'legacyOp com nome de teste deve aparecer apenas em legacyOperationalCandidates'
    );
    assert.ok(
      !legacyList.some((c) => c.id === realOp.id || c.id === PROJECT_COMPANY_ID),
      'Studio oficial nao deve aparecer como candidato de limpeza'
    );

    // Expurgo em lote exige Step-Up Auth
    const noAuthBatch = await apiJson(
      baseUrl,
      '/api/owner/companies/test-demo/purge',
      {
        method: 'POST',
        token: saToken,
        body: { companyIds: [demoA.id, demoB.id] },
      }
    );
    assert.equal(noAuthBatch.status, 403);
    assert.equal(noAuthBatch.json?.error, 'STEP_UP_AUTH_REQUIRED');

    // Expurgo em lote com Step-Up Auth exclui ambas TEST_DEMO e preserva legada e oficial
    const batchRes = await apiJson(
      baseUrl,
      '/api/owner/companies/test-demo/purge',
      {
        method: 'POST',
        token: saToken,
        stepUpToken,
        body: { companyIds: [demoA.id, demoB.id] },
      }
    );
    assert.equal(batchRes.status, 200);
    assert.equal(batchRes.json?.purgedCount, 2);

    assert.equal(await prisma.company.findUnique({ where: { id: demoA.id } }), null);
    assert.equal(await prisma.company.findUnique({ where: { id: demoB.id } }), null);
    assert.ok(await prisma.company.findUnique({ where: { id: legacyOp.id } }));
    assert.ok(await prisma.company.findUnique({ where: { id: realOp.id } }));
  });
});

test('3. Sanitizacao completa de sanitizedSource na continuidade (zero postgresql://, dpg- ou hostname)', async () => {
  assert.equal(
    sanitizeContinuitySourceLabel(
      'postgresql://lumora_prod:Sup3rSecret@dpg-d123abc987-a.oregon-postgres.render.com:5432/banco_app_prod'
    ),
    'Banco Principal (Ambiente Protegido)'
  );
  assert.equal(sanitizeContinuitySourceLabel(''), 'Nenhum backup registrado');
  assert.equal(sanitizeContinuitySourceLabel(null), 'Nenhum backup registrado');

  const suffix = randomUUID().slice(0, 6);
  const { token: saToken } = await seedSuperAdmin(`dr_${suffix}`);

  // Simula registro legado gravado com string de conexao suja no banco
  const dirtyLog = await recordDisasterRecoveryLog(
    {
      backupTimestamp: new Date(),
      sha256: `e40b_dirty_${suffix}`,
      sizeBytes: 2048,
      sanitizedSource:
        'postgresql://user:pass@dpg-dirty-999.render.com/banco_app_40b',
      verifiedRestoreStatus: 'RESTORE_TESTED_SUCCESS',
      verifiedRestoreNotes: 'Teste sanitizacao Etapa 40B',
      totalTables: 76,
      totalRows: 500,
    },
    prisma
  );
  createdDrLogIds.push(dirtyLog.id);

  await withServer(async (baseUrl) => {
    const res = await apiJson(baseUrl, '/api/owner/continuity/status', {
      token: saToken,
    });
    assert.equal(res.status, 200);
    const label = String(res.json?.continuity?.sanitizedSource || '');
    assert.equal(label, 'Banco Principal (Ambiente Protegido)');
    assert.ok(!label.toLowerCase().includes('postgresql://'));
    assert.ok(!label.toLowerCase().includes('dpg-'));
    assert.ok(!label.toLowerCase().includes('render.com'));
    assert.ok(!label.includes('@'));
  });
});

test('4. Gemini ping timeout 18s (GEMINI_PING_TIMEOUT_MS), propagacao de AbortSignal e failover rapido em caso de hang', async () => {
  assert.equal(GEMINI_PING_TIMEOUT_MS, 18000);

  const suffix = randomUUID().slice(0, 6);
  const { superAdmin, token: saToken } = await seedSuperAdmin(
    `gemini_${suffix}`
  );

  const comp = await prisma.company.create({
    data: {
      name: `Empresa Gemini Timeout ${suffix}`,
      cnpj: randomCnpj(),
      status: 'ACTIVE',
      commercialStatus: 'ACTIVE',
    },
  });
  createdCompanyIds.push(comp.id);

  await withServer(async (baseUrl) => {
    const PRIMARY_KEY = `AIzaSyPrimaryTimeout40B_${suffix}`;
    const BACKUP_KEY = `AIzaSyBackupMirror40B_${suffix}`;

    const putRes = await apiJson(
      baseUrl,
      `/api/superadmin/companies/${comp.id}/integrations/gemini`,
      {
        method: 'PUT',
        token: saToken,
        body: {
          apiKey: PRIMARY_KEY,
          geminiModel: 'gemini-3-flash-preview',
          geminiFallbackModel: 'gemini-2.5-flash',
          fallbackApiKey: BACKUP_KEY,
        },
      }
    );
    assert.equal(putRes.status, 200);

    // Caso A: Chave primaria trava -> abortSignal e disparado no timeout e failover para Chave Espelho conclui OK
    let primarySawAbortSignal = false;
    let primaryAbortedBySignal = false;
    let hangBothKeys = false;

    setGeminiClientOverrideForTests((apiKey: string) => ({
      models: {
        list: async () => ({
          page: [
            {
              name: 'models/gemini-3-flash-preview',
              displayName: 'Gemini 3 Flash Preview',
              supportedActions: ['generateContent'],
            },
          ],
        }),
        generateContent: async (reqParams: any) => {
          const signal: AbortSignal | undefined = reqParams?.config?.abortSignal;
          if (apiKey === PRIMARY_KEY || hangBothKeys) {
            if (signal instanceof AbortSignal) {
              primarySawAbortSignal = true;
            }
            return await new Promise((_resolve, reject) => {
              if (!signal) return;
              if (signal.aborted) {
                primaryAbortedBySignal = true;
                const e: any = new Error('aborted');
                e.name = 'AbortError';
                return reject(e);
              }
              signal.addEventListener(
                'abort',
                () => {
                  primaryAbortedBySignal = true;
                  const e: any = new Error('aborted');
                  e.name = 'AbortError';
                  reject(e);
                },
                { once: true }
              );
            });
          }

          return {
            text: 'OK',
            usageMetadata: {
              promptTokenCount: 4,
              candidatesTokenCount: 1,
              totalTokenCount: 5,
            },
          };
        },
      },
    }));

    const failoverResult = await testCompanyGeminiConnection({
      companyId: comp.id,
      actorUserId: superAdmin.id,
      actorName: superAdmin.name,
      pingTimeoutMs: 60,
    });

    assert.equal(primarySawAbortSignal, true, 'abortSignal deve ser repassado ao SDK Gemini');
    assert.equal(primaryAbortedBySignal, true, 'AbortController.abort deve disparar no timeout');
    assert.equal(failoverResult.success, true);
    assert.equal(failoverResult.usedFailover, true);

    // Caso B: Quando primaria e espelho travam, retorna HTTP 504 e mensagem clara de timeout
    hangBothKeys = true;
    const timeoutResult = await testCompanyGeminiConnection({
      companyId: comp.id,
      actorUserId: superAdmin.id,
      actorName: superAdmin.name,
      pingTimeoutMs: 50,
    });
    assert.equal(timeoutResult.success, false);
    assert.equal(timeoutResult.httpStatus, 504);
    assert.ok(
      String(timeoutResult.message || '').includes('Timeout após'),
      `Esperava mensagem de timeout, veio: ${timeoutResult.message}`
    );
  });
});
