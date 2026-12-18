import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import express from 'express';
import jwt from 'jsonwebtoken';
import bcrypt from 'bcrypt';
import { prisma, disconnectPrisma } from '../src/services/prisma';
import companyOperationalConfigRoutes from '../src/routes/companyOperationalConfig';
import uploadRoutes from '../src/routes/upload';
import eventsRoutes from '../src/routes/events';
import booksRoutes from '../src/routes/books';
import clientsRoutes from '../src/routes/clients';
import creditRoutes from '../src/routes/credit';
import appointmentsRoutes from '../src/routes/appointments';
import quotesRoutes from '../src/routes/quotes';
import { securityHeaders } from '../src/middleware/securityMiddleware';
import { renderPublicBuyerConfirmationHtml } from '../src/services/buyerConfirmationService';
import { upsertCompanyOperationalConfig } from '../src/services/companyOperationalConfigService';
import { checkWarranties } from '../src/jobs/warrantyCron';
import { getBrtDateString, toBrtStartOfDay, toBrtEndOfDay } from '../src/utils/brtDate';

process.env.JWT_SECRET =
  process.env.JWT_SECRET || 'lumora_etapa54_test_jwt_secret_99887766';
process.env.EXTERNAL_SERVICES_DISABLED = 'true';

const createdCompanyIds: string[] = [];
const createdTempDirs: string[] = [];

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
  app.use(securityHeaders);
  app.use(express.json());
  app.use('/api/company', companyOperationalConfigRoutes);
  app.use('/api/upload', uploadRoutes);
  app.use('/api/events', eventsRoutes);
  app.use('/api/books', booksRoutes);
  app.use('/api/clients', clientsRoutes);
  app.use('/api/credit', creditRoutes);
  app.use('/api/appointments', appointmentsRoutes);
  app.use('/api/quotes', quotesRoutes);
  return app;
}

async function withServer<T>(run: (baseUrl: string) => Promise<T>): Promise<T> {
  const app = createTestApp();
  const server = http.createServer(app);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address() as AddressInfo;
  try {
    return await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

async function createCompanyWithUsers(label: string) {
  const suffix = randomUUID().slice(0, 8);
  const passwordHash = await bcrypt.hash('SenhaTeste123!', 4);
  const company = await prisma.company.create({
    data: {
      name: `Audit54 ${label} ${suffix}`,
      classification: 'TEST_DEMO',
      isActive: true,
    },
  });
  createdCompanyIds.push(company.id);

  const admin = await prisma.user.create({
    data: {
      name: `Admin ${label}`,
      cpf: `9${Math.floor(1000000000 + Math.random() * 8999999999)}`.slice(0, 11),
      password: passwordHash,
      role: 'ADMIN',
      companyId: company.id,
      active: true,
    },
  });

  const seller = await prisma.user.create({
    data: {
      name: `Seller ${label}`,
      cpf: `8${Math.floor(1000000000 + Math.random() * 8999999999)}`.slice(0, 11),
      password: passwordHash,
      role: 'SELLER',
      companyId: company.id,
      active: true,
    },
  });

  return { company, admin, seller };
}

after(async () => {
  for (const dir of createdTempDirs) {
    try {
      fs.rmSync(dir, { recursive: true, force: true });
    } catch {}
  }
  for (const companyId of createdCompanyIds) {
    try {
      await prisma.creditCommissionAdjustment.deleteMany({ where: { companyId } });
      await prisma.creditCommission.deleteMany({ where: { companyId } });
      await prisma.creditPaymentAllocation.deleteMany({ where: { payment: { companyId } } });
      await prisma.creditPayment.deleteMany({ where: { companyId } });
      await prisma.creditInstallment.deleteMany({ where: { agreement: { companyId } } });
      await prisma.creditAgreement.deleteMany({ where: { companyId } });
      await prisma.sale.deleteMany({ where: { companyId } });
      await prisma.appointment.deleteMany({ where: { client: { companyId } } });
      await prisma.clientTimeline.deleteMany({ where: { client: { companyId } } });
      await prisma.client.deleteMany({ where: { companyId } });
      await prisma.bookBatch.deleteMany({ where: { companyId } });
      await prisma.commercialEvent.deleteMany({ where: { companyId } });
      await prisma.notification.deleteMany({ where: { companyId } });
      await prisma.car.deleteMany({ where: { companyId } });
      await prisma.operationalAuditEvent.deleteMany({ where: { companyId } });
      await prisma.user.deleteMany({ where: { companyId } });
      await prisma.company.delete({ where: { id: companyId } });
    } catch {}
  }
  await disconnectPrisma();
});

test('P0-01 & P0-02: public logo serves ONLY configured logo; upload/file blocks path traversal', async () => {
  const { company: compA, admin: adminA } = await createCompanyWithUsers('FilesA');
  const { company: compB } = await createCompanyWithUsers('FilesB');

  const uploadDirA = path.resolve(__dirname, '../uploads', compA.id);
  fs.mkdirSync(uploadDirA, { recursive: true });
  createdTempDirs.push(uploadDirA);

  fs.writeFileSync(path.join(uploadDirA, 'official-logo.png'), Buffer.from([0x89, 0x50, 0x4e, 0x47]));
  fs.writeFileSync(path.join(uploadDirA, 'private-receipt.png'), Buffer.from([0x89, 0x50, 0x4e, 0x47]));

  await upsertCompanyOperationalConfig({
    companyId: compA.id,
    payload: { companyLogoUrl: `/api/company/public/logo/${compA.id}/official-logo.png` },
    actorUserId: adminA.id,
    actorName: adminA.name,
    actorRole: 'ADMIN',
    ipAddress: '127.0.0.1',
  });

  const tokenA = signToken({ id: adminA.id, role: 'ADMIN', companyId: compA.id, name: adminA.name });

  await withServer(async (baseUrl) => {
    // 1. Official logo -> 200
    const okRes = await fetch(`${baseUrl}/api/company/public/logo/${compA.id}/official-logo.png`);
    assert.equal(okRes.status, 200);
    assert.ok(okRes.headers.get('content-security-policy'), 'CSP header must be present');

    // 2. Private receipt via public logo endpoint -> 404 (blocked!)
    const leakRes = await fetch(`${baseUrl}/api/company/public/logo/${compA.id}/private-receipt.png`);
    assert.equal(leakRes.status, 404);

    // 3. Path traversal on authenticated upload proxy -> 400
    const travRes = await fetch(`${baseUrl}/api/upload/file/${compA.id}/..%2F..%2Fpackage.json`, {
      headers: { Authorization: `Bearer ${tokenA}` },
    });
    assert.equal(travRes.status, 400);

    // 4. Cross-tenant upload read -> 403
    const crossRes = await fetch(`${baseUrl}/api/upload/file/${compB.id}/any.png`, {
      headers: { Authorization: `Bearer ${tokenA}` },
    });
    assert.equal(crossRes.status, 403);
  });
});

test('P0-03: warrantyCron isolates notifications strictly per companyId', async () => {
  const { company: compA, admin: adminA } = await createCompanyWithUsers('CronA');
  const { company: compB, admin: adminB } = await createCompanyWithUsers('CronB');

  const plate = `AUD${randomUUID().slice(0, 4).toUpperCase()}`;
  await prisma.car.create({
    data: {
      plate,
      model: 'Fiorino Audit',
      currentKm: 49500,
      nextOilChangeKm: 50000,
      status: 'AVAILABLE',
      companyId: compA.id,
    },
  });

  await checkWarranties();

  const notifsA = await prisma.notification.findMany({
    where: { recipientId: adminA.id, title: { contains: plate } },
  });
  const notifsB = await prisma.notification.findMany({
    where: { recipientId: adminB.id, title: { contains: plate } },
  });

  assert.ok(notifsA.length >= 1, 'Admin A should receive oil change notification for Company A car');
  assert.equal(notifsB.length, 0, 'Admin B must NEVER receive Company A car notifications');
  assert.equal(compB.id !== compA.id, true);
});

test('P0-04 & P1-01: negative CreditCommissionAdjustment deducts (never adds) & /:id/pay has no recursion', async () => {
  const { company, admin, seller } = await createCompanyWithUsers('CreditSign');
  const client = await prisma.client.create({
    data: {
      name: 'Cliente Crediario Audit',
      sequenceNumber: `AUD54-C-${randomUUID().slice(0, 6)}`,
      companyId: company.id,
      assignedSellerId: seller.id,
      bookStatus: 'SOLD',
      mainContact: '62999990000',
    },
  });
  const sale = await prisma.sale.create({
    data: {
      companyId: company.id,
      clientId: client.id,
      sellerId: seller.id,
      value: 1000,
      paymentMethod: 'CREDIARIO',
      status: 'PAID',
      saleStatus: 'ACTIVE',
      city: 'Goiânia',
    },
  });
  const agreement = await prisma.creditAgreement.create({
    data: {
      companyId: company.id,
      saleId: sale.id,
      clientId: client.id,
      sellerId: seller.id,
      buyerName: 'Cliente Crediario Audit',
      buyerCpf: '12345678901',
      street: 'Rua Teste',
      number: '100',
      neighborhood: 'Centro',
      city: 'Goiânia',
      state: 'GO',
      totalSaleCents: 100000,
      downPaymentCents: 0,
      financedPrincipalCents: 100000,
      remainingPrincipalCents: 100000,
      paidPrincipalCents: 0,
      installmentsCount: 1,
      firstDueDate: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000),
      status: 'ACTIVE',
    },
  });
  const payment = await prisma.creditPayment.create({
    data: {
      companyId: company.id,
      agreementId: agreement.id,
      amountCents: 100000,
      paymentMethod: 'PIX',
      receivedByRole: 'ADMIN',
      receiverUserId: admin.id,
      destination: 'COMPANY_ACCOUNT',
    },
  });
  const commission = await prisma.creditCommission.create({
    data: {
      companyId: company.id,
      agreementId: agreement.id,
      paymentId: payment.id,
      sellerId: seller.id,
      amountCents: 10000, // R$ 100,00
      status: 'RELEASED',
      type: 'DOWN_PAYMENT',
    },
  });
  // Negative debit adjustment (canonical format saved by reverse)
  await prisma.creditCommissionAdjustment.create({
    data: {
      companyId: company.id,
      sellerId: seller.id,
      agreementId: agreement.id,
      paymentId: payment.id,
      amountCents: -4000, // -R$ 40,00 debit
      reason: 'Estorno teste P0-04',
      status: 'PENDING',
    },
  });

  const adminToken = signToken({ id: admin.id, role: 'ADMIN', companyId: company.id, name: admin.name });

  await withServer(async (baseUrl) => {
    // 1. Check sellers-summary reports net R$ 60,00 (NOT R$ 140,00!)
    const summaryRes = await fetch(`${baseUrl}/api/credit/sellers-summary`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(summaryRes.status, 200);
    const summaryBody = await summaryRes.json();
    const list = Array.isArray(summaryBody) ? summaryBody : summaryBody.sellers || [];
    const sellerRow = list.find((s: any) => s.sellerId === seller.id);
    assert.ok(sellerRow, 'Seller row must be present');
    assert.equal(sellerRow.netCommissionPayable, 60, 'Net commission must deduct R$ 40 from R$ 100 = R$ 60');

    // 2. Call POST /commissions/:id/pay (previously infinite recursion!) with idempotencyKey
    const idemKey = `audit54_pay_${randomUUID()}`;
    const payRes = await fetch(`${baseUrl}/api/credit/commissions/${commission.id}/pay`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${adminToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ idempotencyKey: idemKey }),
    });
    assert.equal(payRes.status, 200);
    const payBody = await payRes.json();
    assert.equal(payBody.grossAmount, 100);
    assert.equal(payBody.adjustedAmount, 40);
    assert.equal(payBody.netPaidAmount, 60, 'Net payout must be R$ 60 (never R$ 140!)');

    // 3. Replay with same idempotencyKey returns deduplicated: true
    const replayRes = await fetch(`${baseUrl}/api/credit/commissions/${commission.id}/pay`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${adminToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ idempotencyKey: idemKey }),
    });
    assert.equal(replayRes.status, 200);
    const replayBody = await replayRes.json();
    assert.equal(replayBody.deduplicated, true);
  });
});

test('P0-08, P1-04 & P1-05: clients assignedSeller hides password/cpf; RBAC on events/books; appointments isolated', async () => {
  const { company, admin, seller } = await createCompanyWithUsers('RbacA');
  const client = await prisma.client.create({
    data: {
      name: 'Ficha RBAC',
      sequenceNumber: `AUD54-R-${randomUUID().slice(0, 6)}`,
      companyId: company.id,
      assignedSellerId: seller.id,
      bookStatus: 'DISTRIBUTED',
      mainContact: '62988887777',
    },
  });
  const ev = await prisma.commercialEvent.create({
    data: {
      company: { connect: { id: company.id } },
      name: 'Evento Teste RBAC',
      city: 'Goiânia',
      category: 'RODEIO',
      score: 'HIGH',
    },
  });

  const sellerToken = signToken({ id: seller.id, role: 'SELLER', companyId: company.id, name: seller.name });
  const adminToken = signToken({ id: admin.id, role: 'ADMIN', companyId: company.id, name: admin.name });

  await withServer(async (baseUrl) => {
    // 1. GET /api/clients hides sensitive User fields
    const clientsRes = await fetch(`${baseUrl}/api/clients`, {
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(clientsRes.status, 200);
    const clientsBody = await clientsRes.json();
    const found = clientsBody.find((c: any) => c.id === client.id);
    assert.ok(found?.assignedSeller);
    assert.equal('password' in found.assignedSeller, false, 'password must NOT be exposed');
    assert.equal('cpf' in found.assignedSeller, false, 'cpf must NOT be exposed');

    // 2. SELLER cannot DELETE /api/events/:id
    const delSeller = await fetch(`${baseUrl}/api/events/${ev.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${sellerToken}` },
    });
    assert.equal(delSeller.status, 403);

    // 3. SELLER cannot force-release / force-return-to-stock
    const frSeller = await fetch(`${baseUrl}/api/books/client/${client.id}/force-release`, {
      method: 'PUT',
      headers: { Authorization: `Bearer ${sellerToken}` },
    });
    assert.equal(frSeller.status, 403);

    // 4. ADMIN CAN delete event
    const delAdmin = await fetch(`${baseUrl}/api/events/${ev.id}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${adminToken}` },
    });
    assert.equal(delAdmin.status, 200);

    // 5. GET /api/quotes/random works (duplicate removed)
    const quoteRes = await fetch(`${baseUrl}/api/quotes/random`);
    assert.ok([200, 404].includes(quoteRes.status));
  });
});

test('P1-03 & P2-03: buyer confirmation HTML escapes XSS/quotes with nonce; brtDate anchors to -03:00', () => {
  const html = renderPublicBuyerConfirmationHtml({
    token: "tok'-<script>alert(1)</script>",
    scriptNonce: 'nonce-audit-54',
    prompt: {
      buyerFirstName: "Maria');alert('xss",
      companyName: 'Empresa Teste',
      referenceCode: 'REF-1',
      qrConfig: {},
    },
  });

  assert.ok(html.includes('<script nonce="nonce-audit-54">'), 'Script tag must include CSP nonce');
  assert.ok(!html.includes("'<script>alert(1)</script>'"), 'Raw script tag must not appear unescaped');
  assert.ok(html.includes('const escHtml ='), 'Client-side escHtml helper must be embedded');
  assert.ok(!html.includes("|| 'Maria');alert('xss'"), 'Single quotes must not break JS string literal');

  // 2026-12-18T01:30:00.000Z === 2026-12-17 22:30:00 BRT
  const utcLateNight = new Date('2026-12-18T01:30:00.000Z');
  assert.equal(getBrtDateString(utcLateNight), '2026-12-17');
  assert.equal(toBrtStartOfDay('2026-12-17').toISOString(), '2026-12-17T03:00:00.000Z');
  assert.equal(toBrtEndOfDay('2026-12-17').toISOString(), '2026-12-18T02:59:59.999Z');
});
