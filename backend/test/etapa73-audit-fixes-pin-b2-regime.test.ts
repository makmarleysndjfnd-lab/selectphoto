import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'http';
import crypto from 'crypto';
import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import fs from 'fs';
import os from 'os';
import path from 'path';
import express from 'express';
import { prisma } from '../src/services/prisma';
import authRoutes from '../src/routes/auth';
import superadminRoutes from '../src/routes/superadmin';
import salesRoutes from '../src/routes/sales';
import companyOperationalConfigRoutes from '../src/routes/companyOperationalConfig';
import { purgeCompanyForSuperAdmin } from '../src/services/companyPurgeService';
import {
  archiveFinancialPdf,
  purgeExpiredFinancialPdfs,
} from '../src/services/financialPdfArchiveService';

function signToken(payload: Record<string, any>): string {
  return jwt.sign(payload, process.env.JWT_SECRET!, { expiresIn: '2h' });
}

function reqJson(
  baseUrl: string,
  method: string,
  routePath: string,
  token?: string,
  body?: any
): Promise<{ status: number; body: any }> {
  return new Promise((resolve, reject) => {
    const url = new URL(baseUrl + routePath);
    const data = body !== undefined ? JSON.stringify(body) : undefined;
    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port,
        path: url.pathname + url.search,
        method,
        headers: {
          ...(data ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) } : {}),
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          let parsed: any = text;
          try {
            parsed = JSON.parse(text);
          } catch {
            // keep text
          }
          resolve({ status: res.statusCode || 0, body: parsed });
        });
      }
    );
    req.on('error', reject);
    if (data) req.write(data);
    req.end();
  });
}

function postMultipartReceipt(
  baseUrl: string,
  routePath: string,
  token: string,
  fields: Record<string, string>,
  fileBuffer: Buffer,
  fileName = 'comprovante.png'
): Promise<{ status: number; body: any }> {
  return new Promise((resolve, reject) => {
    const boundary = `----LumoraE73Boundary${Date.now()}`;
    const parts: Buffer[] = [];
    for (const [k, v] of Object.entries(fields)) {
      parts.push(
        Buffer.from(
          `--${boundary}\r\nContent-Disposition: form-data; name="${k}"\r\n\r\n${v}\r\n`,
          'utf8'
        )
      );
    }
    parts.push(
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="receipt"; filename="${fileName}"\r\nContent-Type: image/png\r\n\r\n`,
        'utf8'
      )
    );
    parts.push(fileBuffer);
    parts.push(Buffer.from(`\r\n--${boundary}--\r\n`, 'utf8'));
    const payload = Buffer.concat(parts);

    const url = new URL(baseUrl + routePath);
    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port,
        path: url.pathname + url.search,
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': `multipart/form-data; boundary=${boundary}`,
          'Content-Length': payload.length,
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          const text = Buffer.concat(chunks).toString('utf8');
          let parsed: any = text;
          try {
            parsed = JSON.parse(text);
          } catch {
            // keep text
          }
          resolve({ status: res.statusCode || 0, body: parsed });
        });
      }
    );
    req.on('error', reject);
    req.write(payload);
    req.end();
  });
}

describe('ETAPA 73 — Hardening Pós-Auditoria (PIN Replay/Expiry, Cenário 0, PUT bookQuantity, Cron B2, /company/features)', () => {
  let server: http.Server;
  let baseUrl = '';
  const suffix = String(Date.now()).slice(-6);

  let superAdminId = '';
  let superAdminToken = '';
  let companyId = '';
  let adminToken = '';
  let sellerId = '';
  let sellerToken = '';
  let client1Id = '';
  let client2Id = '';
  let client3Id = '';
  let client4Id = '';

  const tinyPng = Buffer.from(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    'base64'
  );

  before(async () => {
    const app = express();
    app.use(express.json({ limit: '10mb' }));
    app.use('/api/auth', authRoutes);
    app.use('/api/superadmin', superadminRoutes);
    app.use('/api/sales', salesRoutes);
    app.use('/api/company', companyOperationalConfigRoutes);

    await new Promise<void>((resolve) => {
      server = app.listen(0, '127.0.0.1', () => {
        const addr = server.address() as any;
        baseUrl = `http://127.0.0.1:${addr.port}`;
        resolve();
      });
    });

    const pwdHash = await bcrypt.hash('Test1234!', 10);
    const sa = await prisma.user.create({
      data: {
        name: `SA E73 ${suffix}`,
        cpf: `99300${suffix}`,
        email: `sa.e73.${suffix}@lumora.test`,
        password: pwdHash,
        role: 'SUPER_ADMIN',
        companyId: null,
        active: true,
      },
    });
    superAdminId = sa.id;
    superAdminToken = signToken({ id: sa.id, role: 'SUPER_ADMIN', companyId: null });

    const createRes = await reqJson(baseUrl, 'POST', '/api/superadmin/companies', superAdminToken, {
      name: `Fox Audit E73 ${suffix}`,
      tradeName: `Fox Audit ${suffix}`,
      classification: 'TEST_DEMO',
      planPreset: 'MONTHLY_COMMISSION',
      closingCycleDay: 15,
      adminName: `Admin E73 ${suffix}`,
      adminCpf: `88300${suffix}`,
      adminEmail: `admin.e73.${suffix}@lumora.test`,
      adminPassword: 'AdminE73!123',
    });
    assert.equal(createRes.status, 201, `Falha criar empresa E73: ${JSON.stringify(createRes.body)}`);
    companyId = createRes.body.id;

    const loginRes = await reqJson(baseUrl, 'POST', '/api/auth/login', undefined, {
      login: `admin.e73.${suffix}@lumora.test`,
      password: 'AdminE73!123',
    });
    assert.equal(loginRes.status, 200);
    adminToken = loginRes.body.token;

    const s = await prisma.user.create({
      data: {
        name: `Vendedor E73 ${suffix}`,
        cpf: `77300${suffix}`,
        password: pwdHash,
        role: 'SELLER',
        companyId,
        active: true,
        customVirginCommissionPercent: 25,
      },
    });
    sellerId = s.id;
    sellerToken = signToken({ id: s.id, role: 'SELLER', companyId });

    const mkClient = (n: number) =>
      prisma.client.create({
        data: {
          name: `Cliente E73 ${n} ${suffix}`,
          sequenceNumber: `73${n}${suffix}`,
          visibleCode: `E73-${n}${suffix}`,
          city: 'Goiania',
          companyId,
          assignedSellerId: sellerId,
          bookStatus: 'DISTRIBUTED',
          outcomeStatus: 'PENDING',
        },
      });
    const [c1, c2, c3, c4] = await Promise.all([mkClient(1), mkClient(2), mkClient(3), mkClient(4)]);
    client1Id = c1.id;
    client2Id = c2.id;
    client3Id = c3.id;
    client4Id = c4.id;
  });

  after(async () => {
    if (server) {
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
    if (companyId) {
      try {
        await purgeCompanyForSuperAdmin({
          companyId,
          actorUserId: superAdminId,
          actorName: 'SA E73 Cleanup',
          actorRole: 'SUPER_ADMIN',
        });
      } catch {
        // ignore cleanup error
      }
    }
    if (superAdminId) {
      await prisma.user.delete({ where: { id: superAdminId } }).catch(() => {});
    }
  });

  it('1. PIN já CONSUMED é bloqueado em replay e PIN expirado (expiresAt passado) é rejeitado', async () => {
    const pinRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/generate-pin', adminToken, {
      fichaCode: `E73-1${suffix}`,
      bookQuantity: 1,
      authorizedValue: 220,
      reason: 'Desconto pontual E73',
    });
    assert.equal(pinRes.status, 201);
    const pin = pinRes.body.pin;
    const reqId = pinRes.body.overrideRequestId;

    // 1º uso: sucesso
    const firstSale = await reqJson(baseUrl, 'POST', '/api/sales', sellerToken, {
      clientId: client1Id,
      city: 'Goiania',
      value: 220,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'PIX',
      priceOverridePin: pin,
    });
    assert.equal(firstSale.status, 201, `1º uso do PIN deveria aprovar: ${JSON.stringify(firstSale.body)}`);

    const consumedRow = await prisma.salePriceOverrideRequest.findUnique({ where: { id: reqId } });
    assert.equal(consumedRow?.status, 'CONSUMED');

    // Simula cancelamento/reabertura da ficha para tentar replay do MESMO PIN na mesma ficha
    await prisma.salePayment.deleteMany({ where: { saleId: firstSale.body.id } });
    await prisma.sale.delete({ where: { id: firstSale.body.id } });
    await prisma.client.update({
      where: { id: client1Id },
      data: { outcomeStatus: 'PENDING' },
    });

    const replaySale = await reqJson(baseUrl, 'POST', '/api/sales', sellerToken, {
      clientId: client1Id,
      city: 'Goiania',
      value: 220,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'PIX',
      priceOverridePin: pin,
    });
    assert.equal(replaySale.status, 400);
    assert.equal(replaySale.body.code, 'MINIMUM_BOOK_PRICE_NOT_MET');

    // PIN expirado (expiresAt no passado) deve ser rejeitado
    const expPinRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/generate-pin', adminToken, {
      fichaCode: `E73-2${suffix}`,
      bookQuantity: 1,
      authorizedValue: 210,
      reason: 'PIN que vai expirar',
    });
    assert.equal(expPinRes.status, 201);
    await prisma.salePriceOverrideRequest.update({
      where: { id: expPinRes.body.overrideRequestId },
      data: { expiresAt: new Date(Date.now() - 60_000) },
    });

    const expiredAttempt = await reqJson(baseUrl, 'POST', '/api/sales', sellerToken, {
      clientId: client2Id,
      city: 'Goiania',
      value: 210,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'PIX',
      priceOverridePin: expPinRes.body.pin,
    });
    assert.equal(expiredAttempt.status, 400);
    assert.equal(expiredAttempt.body.code, 'MINIMUM_BOOK_PRICE_NOT_MET');
  });

  it('2. Cenário 0 (regularização de venda PENDING_RECEIPT) marca override como CONSUMED com saleId', async () => {
    // Criar venda pendente (sem receiptUrl) para entrar no Cenário 0 de finalizeSaleWithReceipt
    const pendingSale = await prisma.sale.create({
      data: {
        clientId: client3Id,
        sellerId,
        companyId,
        city: 'Goiania',
        value: 240,
        bookQuantity: 1,
        product: 'Book',
        hasCover: false,
        status: 'PENDING_RECEIPT',
        paymentStatus: 'PENDING_RECEIPT',
        paymentMethod: 'PIX',
      },
    });

    const pinRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/generate-pin', adminToken, {
      fichaCode: `E73-3${suffix}`,
      bookQuantity: 1,
      authorizedValue: 240,
      reason: 'Regularização cenário 0',
    });
    assert.equal(pinRes.status, 201);

    const finalizeRes = await postMultipartReceipt(
      baseUrl,
      '/api/sales/with-receipt',
      sellerToken,
      {
        clientId: client3Id,
        city: 'Goiania',
        value: '240',
        bookQuantity: '1',
        product: 'Book',
        paymentMethod: 'PIX',
        priceOverridePin: pinRes.body.pin,
      },
      tinyPng
    );
    assert.ok(
      finalizeRes.status === 200 || finalizeRes.status === 201,
      `Esperado 200/201 no Cenário 0: ${JSON.stringify(finalizeRes.body)}`
    );

    const afterRow = await prisma.salePriceOverrideRequest.findUnique({
      where: { id: pinRes.body.overrideRequestId },
    });
    assert.equal(afterRow?.status, 'CONSUMED', 'Cenário 0 deve marcar override como CONSUMED');
    assert.equal(afterRow?.saleId, pendingSale.id);
  });

  it('3. PUT /api/sales/:id alterando apenas bookQuantity acima do piso é bloqueado com 400 MINIMUM_BOOK_PRICE_NOT_MET', async () => {
    // Venda válida: 1 book por R$ 400 (>= R$ 300)
    const saleRes = await reqJson(baseUrl, 'POST', '/api/sales', sellerToken, {
      clientId: client4Id,
      city: 'Goiania',
      value: 400,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'CASH',
    });
    assert.equal(saleRes.status, 201);

    // Vendedor tenta burlar alterando apenas bookQuantity para 3 (3 × R$ 300 = R$ 900 > R$ 400) sem mandar value!
    const putRes = await reqJson(baseUrl, 'PUT', `/api/sales/${saleRes.body.id}`, sellerToken, {
      bookQuantity: 3,
    });
    assert.equal(putRes.status, 400, `Esperado 400 ao elevar bookQuantity sem reenviar value: ${JSON.stringify(putRes.body)}`);
    assert.equal(putRes.body.code, 'MINIMUM_BOOK_PRICE_NOT_MET');
    assert.equal(putRes.body.minimumRequiredCents, 90000);
  });

  it('4. Purge de PDFs 365d preserva no banco o registro quando deleção no B2 falha e apaga apenas os deletados com sucesso', async () => {
    const pastExpiry = new Date(Date.now() - 24 * 60 * 60 * 1000);
    const pdfOk = await archiveFinancialPdf({
      companyId,
      userId: sellerId,
      documentType: 'ADVANCE_RECEIPT',
      title: `PDF OK B2 ${suffix}`,
      employeeName: `Vendedor E73 ${suffix}`,
      amountCents: 10000,
      spec: {
        companyName: `Fox Audit ${suffix}`,
        documentTitle: 'TESTE B2 OK',
        protocolCode: `B2OK-${suffix}`,
        issuedAt: new Date(),
        sections: [{ heading: 'Teste', rows: [{ label: 'Valor', value: 'R$ 100,00' }] }],
      },
    });
    const pdfFail = await archiveFinancialPdf({
      companyId,
      userId: sellerId,
      documentType: 'ADVANCE_RECEIPT',
      title: `PDF FAIL B2 ${suffix}`,
      employeeName: `Vendedor E73 ${suffix}`,
      amountCents: 20000,
      spec: {
        companyName: `Fox Audit ${suffix}`,
        documentTitle: 'TESTE B2 FAIL',
        protocolCode: `B2FAIL-${suffix}`,
        issuedAt: new Date(),
        sections: [{ heading: 'Teste', rows: [{ label: 'Valor', value: 'R$ 200,00' }] }],
      },
    });

    await prisma.storedFinancialPdf.update({
      where: { id: pdfOk.id },
      data: { storageKey: `financial-pdfs/${companyId}/ok-${suffix}.pdf`, expiresAt: pastExpiry },
    });
    await prisma.storedFinancialPdf.update({
      where: { id: pdfFail.id },
      data: { storageKey: `financial-pdfs/${companyId}/fail-${suffix}.pdf`, expiresAt: pastExpiry },
    });

    const purgeRes = await purgeExpiredFinancialPdfs(new Date(), {
      deleteB2Object: async (_bucket, key) => {
        if (key.includes(`fail-${suffix}`)) {
          throw new Error('Simulated B2 S3 503 outage');
        }
      },
    });

    assert.equal(purgeRes.deletedCount, 1);
    assert.equal(purgeRes.s3DeletedCount, 1);
    assert.equal(purgeRes.failedB2Count, 1);

    const stillInDbFail = await prisma.storedFinancialPdf.findUnique({ where: { id: pdfFail.id } });
    const goneFromDbOk = await prisma.storedFinancialPdf.findUnique({ where: { id: pdfOk.id } });
    assert.ok(stillInDbFail, 'Registro cuja deleção no B2 falhou deve permanecer no banco para retry');
    assert.equal(goneFromDbOk, null, 'Registro deletado no B2 deve ser removido do banco');
  });

  it('5. GET /api/company/features retorna operationalRegime completo com os 9 campos', async () => {
    const featRes = await reqJson(baseUrl, 'GET', '/api/company/features', adminToken);
    assert.equal(featRes.status, 200);
    assert.equal(featRes.body.planPreset, 'MONTHLY_COMMISSION');
    assert.ok(featRes.body.operationalRegime, 'operationalRegime deve estar presente em GET /api/company/features');
    assert.equal(featRes.body.operationalRegime.closingMode, 'MONTHLY');
    assert.equal(featRes.body.operationalRegime.closingCycleDay, 15);
    assert.equal(featRes.body.operationalRegime.requireSaleReceiptPhoto, false);
    assert.equal(featRes.body.operationalRegime.minBookSalePriceEnabled, true);
    assert.equal(featRes.body.operationalRegime.minBookSalePriceCents, 30000);
    assert.equal(featRes.body.operationalRegime.requireAdvanceSignature, true);
    assert.equal(featRes.body.operationalRegime.autoDeductAdvancesOnClosing, true);
    assert.equal(featRes.body.operationalRegime.showMonthlyExtractToStaff, true);
    assert.equal(featRes.body.operationalRegime.enableBaseSalaryField, false);
  });
});
