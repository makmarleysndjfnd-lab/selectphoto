import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'http';
import crypto from 'crypto';
import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import express from 'express';
import { prisma } from '../src/services/prisma';
import authRoutes from '../src/routes/auth';
import ownerRoutes from '../src/routes/owner';
import superadminRoutes from '../src/routes/superadmin';
import salesRoutes from '../src/routes/sales';
import statsRoutes from '../src/routes/stats';
import financeRoutes from '../src/routes/finance';
import closingRoutes from '../src/routes/closing';
import advancesRoutes from '../src/routes/advances';
import monthlyStaffClosingRoutes from '../src/routes/monthlyStaffClosing';
import { purgeExpiredFinancialPdfs } from '../src/services/financialPdfArchiveService';
import { deleteCompanyAsSuperAdmin } from '../src/services/companyPurgeService';

function signToken(payload: Record<string, unknown>): string {
  return jwt.sign(payload, process.env.JWT_SECRET!, { expiresIn: '2h' });
}

async function reqJson(
  baseUrl: string,
  method: string,
  urlPath: string,
  token?: string,
  body?: unknown
): Promise<{ status: number; body: any; raw: Buffer; headers: http.IncomingHttpHeaders }> {
  return await new Promise((resolve, reject) => {
    const u = new URL(`${baseUrl}${urlPath}`);
    const payload = body !== undefined ? JSON.stringify(body) : undefined;
    const req = http.request(
      {
        hostname: u.hostname,
        port: u.port,
        path: `${u.pathname}${u.search}`,
        method,
        headers: {
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
          ...(payload
            ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) }
            : {}),
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (c) => chunks.push(Buffer.from(c)));
        res.on('end', () => {
          const raw = Buffer.concat(chunks);
          let parsed: any = raw.toString('utf8');
          try {
            parsed = JSON.parse(parsed);
          } catch {
            // binary PDF or plain text
          }
          resolve({ status: res.statusCode || 0, body: parsed, raw, headers: res.headers });
        });
      }
    );
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

const FAKE_SIG_BASE64 = `data:image/png;base64,${Buffer.from('LUMORA_FAKE_SIGNATURE_PNG_BYTES_1234567890').toString('base64')}`;

describe('ETAPA 69 — Modelo Fox Fotos (Mensal, Sem Capa, Foto Opcional, PIN R$300, Vale, Multas Assinadas e PDFs 365d)', { concurrency: 1 }, () => {
  let server: http.Server;
  let baseUrl = '';
  const suffix = Date.now().toString().slice(-6);
  let superAdminId = '';
  let superAdminToken = '';
  let foxCompanyId = '';
  let foxAdminId = '';
  let foxAdminToken = '';
  let seller1Id = '';
  let seller1Token = '';
  let seller2Id = '';
  let seller2Token = '';
  let client1Id = '';
  let client2Id = '';
  let client3Id = '';
  let client4Id = '';

  before(async () => {
    const app = express();
    app.use(express.json({ limit: '20mb' }));
    app.use('/api/auth', authRoutes);
    app.use('/api/owner', ownerRoutes);
    app.use('/api/superadmin', superadminRoutes);
    app.use('/api/sales', salesRoutes);
    app.use('/api/stats', statsRoutes);
    app.use('/api/finance', financeRoutes);
    app.use('/api/closing', closingRoutes);
    app.use('/api/advances', advancesRoutes);
    app.use('/api/monthly-closing', monthlyStaffClosingRoutes);

    await new Promise<void>((resolve) => {
      server = app.listen(0, '127.0.0.1', () => {
        const addr = server.address() as { port: number };
        baseUrl = `http://127.0.0.1:${addr.port}`;
        resolve();
      });
    });

    const pwdHash = await bcrypt.hash('Test1234!', 10);
    const superAdmin = await prisma.user.create({
      data: {
        name: `SuperAdmin E69 ${suffix}`,
        cpf: `99100${suffix}`,
        email: `super.e69.${suffix}@lumora.test`,
        password: pwdHash,
        role: 'SUPER_ADMIN',
        companyId: null,
        active: true,
      },
    });
    superAdminId = superAdmin.id;
    superAdminToken = signToken({
      id: superAdmin.id,
      role: 'SUPER_ADMIN',
      companyId: null,
    });
  });

  after(async () => {
    if (server) {
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
    if (foxCompanyId) {
      try {
        await deleteCompanyAsSuperAdmin({
          companyId: foxCompanyId,
          actorUserId: superAdminId,
          actorName: 'Test Cleanup',
          actorRole: 'SUPER_ADMIN',
        });
      } catch {
        // fallback cleanup
      }
    }
    if (superAdminId) {
      await prisma.user.delete({ where: { id: superAdminId } }).catch(() => {});
    }
  });

  it('1. Cria empresa Fox Fotos com preset MONTHLY_COMMISSION, bloqueia Capa (403) e contabiliza venda sem foto em Stats/Finance/Closing (100% espécie)', async () => {
    const createRes = await reqJson(baseUrl, 'POST', '/api/superadmin/companies', superAdminToken, {
      name: `Fox Fotos E69 ${suffix}`,
      tradeName: `Fox Fotos ${suffix}`,
      classification: 'TEST_DEMO',
      planPreset: 'MONTHLY_COMMISSION',
      closingCycleDay: 10,
      adminName: `Admin Fox ${suffix}`,
      adminCpf: `88100${suffix}`,
      adminEmail: `admin.fox.${suffix}@lumora.test`,
      adminPassword: 'FoxAdmin123!',
    });
    assert.equal(createRes.status, 201, `Esperado 201 ao criar Fox Fotos: ${JSON.stringify(createRes.body)}`);
    foxCompanyId = createRes.body.id;
    foxAdminId = createRes.body.initialAdmin.id;
    assert.equal(createRes.body.planPreset, 'MONTHLY_COMMISSION');
    assert.equal(createRes.body.companyFeatures.estoqueCapas, false);

    // Login Admin Fox retorna operationalRegime completo
    const loginRes = await reqJson(baseUrl, 'POST', '/api/auth/login', undefined, {
      login: `admin.fox.${suffix}@lumora.test`,
      password: 'FoxAdmin123!',
    });
    assert.equal(loginRes.status, 200);
    foxAdminToken = loginRes.body.token;
    assert.equal(loginRes.body.operationalRegime.closingMode, 'MONTHLY');
    assert.equal(loginRes.body.operationalRegime.closingCycleDay, 10);
    assert.equal(loginRes.body.operationalRegime.requireSaleReceiptPhoto, false);
    assert.equal(loginRes.body.operationalRegime.minBookSalePriceEnabled, true);
    assert.equal(loginRes.body.operationalRegime.minBookSalePriceCents, 30000);

    // Criar 2 vendedores na Fox Fotos (25% comissão)
    const pwdHash = await bcrypt.hash('Seller123!', 10);
    const s1 = await prisma.user.create({
      data: {
        name: `Mauricio Fox ${suffix}`,
        cpf: `77100${suffix}`,
        password: pwdHash,
        role: 'SELLER',
        companyId: foxCompanyId,
        active: true,
        customVirginCommissionPercent: 25,
      },
    });
    seller1Id = s1.id;
    seller1Token = signToken({ id: s1.id, role: 'SELLER', companyId: foxCompanyId });

    const s2 = await prisma.user.create({
      data: {
        name: `Carlos Fox ${suffix}`,
        cpf: `77200${suffix}`,
        password: pwdHash,
        role: 'SELLER',
        companyId: foxCompanyId,
        active: true,
        customVirginCommissionPercent: 25,
      },
    });
    seller2Id = s2.id;
    seller2Token = signToken({ id: s2.id, role: 'SELLER', companyId: foxCompanyId });

    // Criar 4 fichas (com QR/visibleCode intacto!)
    const mkClient = (num: number, sellerId: string) =>
      prisma.client.create({
        data: {
          name: `Cliente Fox ${num} ${suffix}`,
          sequenceNumber: `${num}${suffix}`,
          visibleCode: `FX-${num}${suffix}`,
          city: 'Goiania',
          companyId: foxCompanyId,
          assignedSellerId: sellerId,
          bookStatus: 'DISTRIBUTED',
          outcomeStatus: 'PENDING',
        },
      });
    const [c1, c2, c3, c4] = await Promise.all([
      mkClient(1, seller1Id),
      mkClient(2, seller1Id),
      mkClient(3, seller1Id),
      mkClient(4, seller2Id),
    ]);
    client1Id = c1.id;
    client2Id = c2.id;
    client3Id = c3.id;
    client4Id = c4.id;

    // 1a. Tentativa de venda com Capa deve ser bloqueada com 403 FEATURE_DISABLED
    const coverRes = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client1Id,
      city: 'Goiania',
      value: 400,
      bookQuantity: 1,
      product: 'Book + Capa',
      hasCover: true,
      paymentMethod: 'CREDIT',
    });
    assert.equal(coverRes.status, 403);
    assert.equal(coverRes.body.code, 'FEATURE_DISABLED');
    assert.equal(coverRes.body.feature, 'estoqueCapas');

    // 1b. Venda sem foto de comprovante (R$ 1.000 no Crédito) nasce PRONTO / PAID imediatamente!
    const sale1Res = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client1Id,
      city: 'Goiania',
      value: 1000,
      bookQuantity: 2,
      product: 'Book + Midia',
      hasCover: false,
      paymentMethod: 'CREDIT',
    });
    assert.equal(sale1Res.status, 201, `Esperado 201 na venda sem foto: ${JSON.stringify(sale1Res.body)}`);
    assert.equal(sale1Res.body.status, 'PRONTO');
    assert.equal(sale1Res.body.paymentStatus, 'PAID');
    assert.equal(sale1Res.body.hasCover, false);
    assert.equal(sale1Res.body.receiptUrl, null);
    assert.equal(sale1Res.body.bookQuantity, 2);

    // 1c. Venda em DINHEIRO (R$ 400) sem foto -> no fechamento diário (modo MONTHLY), repasse esperado = 100% (R$ 400) sem descontar comissão no dia!
    const saleCashRes = await reqJson(baseUrl, 'POST', '/api/sales', seller2Token, {
      clientId: client4Id,
      city: 'Goiania',
      value: 400,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'CASH',
    });
    assert.equal(saleCashRes.status, 201);

    const dailyRes = await reqJson(baseUrl, 'GET', `/api/closing/daily/${seller2Id}`, foxAdminToken);
    assert.equal(dailyRes.status, 200);
    assert.equal(dailyRes.body.closingMode, 'MONTHLY');
    assert.equal(dailyRes.body.cashValue, 400);
    assert.equal(dailyRes.body.cashHandoverRequired, 400);
    assert.equal(dailyRes.body.repasseDebt, 400, 'Modo MONTHLY deve exigir repasse de 100% do dinheiro vivo no dia');

    // 1d. Stats e Finance Health contabilizam vendas sem foto da Fox Fotos!
    const [statsRes, healthRes] = await Promise.all([
      reqJson(baseUrl, 'GET', '/api/stats/books', foxAdminToken),
      reqJson(baseUrl, 'GET', '/api/finance/health', foxAdminToken),
    ]);
    assert.equal(statsRes.status, 200);
    assert.equal(healthRes.status, 200);
    assert.ok(Number(healthRes.body?.kpis?.receita || 0) >= 1400);
  });

  it('2. Trava R$ 300 × Quantidade bloqueia vendedor e destrava via PIN offline de 6 dígitos E via aprovação online do Admin', async () => {
    // 2 books × R$ 300 = R$ 600 mínimo; vendedor tenta R$ 500 -> BLOQUEADO!
    const blockedRes = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client2Id,
      city: 'Goiania',
      value: 500,
      bookQuantity: 2,
      product: 'Book + Defeito',
      paymentMethod: 'PIX',
    });
    assert.equal(blockedRes.status, 400);
    assert.equal(blockedRes.body.code, 'MINIMUM_BOOK_PRICE_NOT_MET');
    assert.equal(blockedRes.body.minimumRequiredCents, 60000);

    // Admin gera PIN offline de 6 dígitos para ficha FX-2{suffix}, 2 books, R$ 480,00 -> depois ALTERA para R$ 500,00 -> testa REVOGAÇÃO em outro PIN!
    const pinDraftRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/generate-pin', foxAdminToken, {
      fichaCode: `FX-2${suffix}`,
      bookQuantity: 2,
      authorizedValue: 480,
      reason: 'Rascunho inicial de desconto',
    });
    assert.equal(pinDraftRes.status, 201);
    assert.match(pinDraftRes.body.pin, /^\d{6}$/);
    assert.ok(pinDraftRes.body.overrideRequestId);

    // Alterar PIN via PUT /api/sales/price-override/:id -> regera PIN para R$ 500,00
    const pinEditRes = await reqJson(
      baseUrl,
      'PUT',
      `/api/sales/price-override/${pinDraftRes.body.overrideRequestId}`,
      foxAdminToken,
      {
        bookQuantity: 2,
        authorizedValue: 500,
        reason: 'Book com pequena avaria na capa interna',
      }
    );
    assert.equal(pinEditRes.status, 200, `Esperado 200 ao alterar PIN: ${JSON.stringify(pinEditRes.body)}`);
    assert.match(pinEditRes.body.pin, /^\d{6}$/);
    assert.notEqual(pinEditRes.body.pin, pinDraftRes.body.pin);

    // Criar e REVOGAR (DELETE) um PIN para ficha FX-3 e garantir que PIN revogado seja bloqueado na venda!
    const pinToRevokeRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/generate-pin', foxAdminToken, {
      fichaCode: `FX-3${suffix}`,
      bookQuantity: 1,
      authorizedValue: 180,
      reason: 'PIN temporario para teste de exclusao',
    });
    assert.equal(pinToRevokeRes.status, 201);
    const delPinRes = await reqJson(
      baseUrl,
      'DELETE',
      `/api/sales/price-override/${pinToRevokeRes.body.overrideRequestId}`,
      foxAdminToken,
      { reason: 'Desconto cancelado pelo gestor' }
    );
    assert.equal(delPinRes.status, 200);
    assert.equal(delPinRes.body.revoked, true);

    const revokedAttempt = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client3Id,
      city: 'Goiania',
      value: 180,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'PIX',
      priceOverridePin: pinToRevokeRes.body.pin,
    });
    assert.equal(revokedAttempt.status, 400);
    assert.equal(revokedAttempt.body.code, 'MINIMUM_BOOK_PRICE_NOT_MET');

    // Vendedor envia venda com o PIN editado/atualizado -> LIBERADA!
    const okPinSale = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client2Id,
      city: 'Goiania',
      value: 500,
      bookQuantity: 2,
      product: 'Book + Defeito',
      paymentMethod: 'PIX',
      priceOverridePin: pinEditRes.body.pin,
      priceOverrideReason: 'Liberado via PIN offline',
    });
    assert.equal(okPinSale.status, 201, `Esperado 201 com PIN offline: ${JSON.stringify(okPinSale.body)}`);
    assert.equal(okPinSale.body.priceOverridePinUsed, true);

    // Fluxo Online: ficha 3 (1 book por R$ 200 < R$ 300)
    const reqOvRes = await reqJson(baseUrl, 'POST', '/api/sales/price-override/request', seller1Token, {
      clientId: client3Id,
      bookQuantity: 1,
      requestedValue: 200,
      reason: 'Desconto especial cliente antigo',
    });
    assert.equal(reqOvRes.status, 201);
    const reqId = reqOvRes.body.request.id;

    const revRes = await reqJson(baseUrl, 'POST', `/api/sales/price-override/${reqId}/review`, foxAdminToken, {
      decision: 'APPROVED',
    });
    assert.equal(revRes.status, 200);
    assert.equal(revRes.body.request.status, 'APPROVED');

    const okOnlineSale = await reqJson(baseUrl, 'POST', '/api/sales', seller1Token, {
      clientId: client3Id,
      city: 'Goiania',
      value: 200,
      bookQuantity: 1,
      product: 'Book',
      paymentMethod: 'DEBIT',
      priceOverrideRequestId: reqId,
    });
    assert.equal(okOnlineSale.status, 201);

    // Cancelar venda 3 DENTRO do ciclo mensal ABERTO não deve gerar débito duplicado de comissão!
    const cancelRes = await reqJson(
      baseUrl,
      'POST',
      `/api/sales/${okOnlineSale.body.id}/refund-or-cancel`,
      foxAdminToken,
      {
        type: 'FULL_CANCELLATION',
        reason: 'Cliente desistiu no mesmo ciclo aberto',
      }
    );
    assert.equal(cancelRes.status, 201);
    assert.equal(cancelRes.body.commissionAlreadyAccounted, false);
    assert.equal(cancelRes.body.sellerAdvanceEntry, null);
  });

  it('3. Vale Funcionário (solicitação rua + aprovação Admin + vale remoto com assinatura) + Multa de Trânsito com bloqueio até assinar + Fechamento Mensal + PDFs 365 dias', async () => {
    // 3a. Vendedor 1 solicita vale na rua (R$ 100) com assinatura -> PENDING_ADMIN_APPROVAL (não conta no saldo ainda!)
    const reqAdvRes = await reqJson(baseUrl, 'POST', '/api/advances/request', seller1Token, {
      amount: 100,
      category: 'SALARY_ADVANCE',
      notes: 'Emprestimo emergencial na rota',
      signatureBase64: FAKE_SIG_BASE64,
    });
    assert.equal(reqAdvRes.status, 201);
    assert.equal(reqAdvRes.body.entry.status, 'PENDING_ADMIN_APPROVAL');
    assert.equal(reqAdvRes.body.statement.summary.totalOpenCents, 0);

    // Admin lista aba unificada Vale Funcionário
    const staffList = await reqJson(baseUrl, 'GET', '/api/advances/staff?role=ALL', foxAdminToken);
    assert.equal(staffList.status, 200);
    assert.equal(staffList.body.summary.pendingAdminApprovalsCount, 1);

    // Admin aprova o vale de R$ 100 -> entra no saldo e gera PDF 365 dias!
    const approveAdv = await reqJson(
      baseUrl,
      'POST',
      `/api/advances/${reqAdvRes.body.entry.id}/approve`,
      foxAdminToken,
      { decision: 'APPROVED' }
    );
    assert.equal(approveAdv.status, 200);
    assert.equal(approveAdv.body.entry.status, 'APPROVED');
    assert.ok(approveAdv.body.entry.pdfDocumentId, 'Vale aprovado deve gerar PDF 365 dias');
    assert.equal(approveAdv.body.statement.summary.totalOpenCents, 10000);

    // 3b. Admin lança vale remoto de R$ 50 para Vendedor 1 (sem assinatura ainda) -> já entra no saldo contra evasão!
    const remoteAdv = await reqJson(baseUrl, 'POST', '/api/advances', foxAdminToken, {
      userId: seller1Id,
      amount: 50,
      category: 'CASH_DRAWER_WITHDRAWAL',
      requestRemoteSignature: true,
      notes: 'Pix enviado pela empresa na rua',
    });
    assert.equal(remoteAdv.status, 201);
    assert.equal(remoteAdv.body.entry.status, 'PENDING_STAFF_SIGNATURE');
    assert.equal(remoteAdv.body.statement.summary.totalOpenCents, 15000);

    // Vendedor 1 assina remotamente o vale de R$ 50 -> status APPROVED + PDF gerado!
    const signAdv = await reqJson(
      baseUrl,
      'POST',
      `/api/advances/${remoteAdv.body.entry.id}/sign`,
      seller1Token,
      { signatureBase64: FAKE_SIG_BASE64 }
    );
    assert.equal(signAdv.status, 200);
    assert.equal(signAdv.body.entry.status, 'APPROVED');
    assert.ok(signAdv.body.entry.pdfDocumentId);

    // 3c. Admin lança MULTA DE TRÂNSITO (R$ 125,00) no acerto mensal do Vendedor 1 (sem assinatura ainda)
    // Comissão atual do Vendedor 1: 25% de (R$ 1.000 + R$ 500) = R$ 375,00 (37500 centavos)
    // Vales = R$ 150,00 (15000); Multa = R$ 125,00 (12500); Bônus = R$ 50,00 (5000)
    // Esperado após assinatura: 375 + 50 - 150 - 125 = R$ 150,00 líquidos!
    const fineRes = await reqJson(baseUrl, 'POST', '/api/monthly-closing/adjustments', foxAdminToken, {
      userId: seller1Id,
      type: 'DEDUCTION',
      category: 'TRAFFIC_FINE',
      description: 'Multa radar BR-153 placa ABC-1234',
      amount: 125,
    });
    assert.equal(fineRes.status, 201);
    assert.equal(fineRes.body.adjustment.status, 'PENDING_STAFF_SIGNATURE');

    // Bônus de meta R$ 50,00
    const bonusRes = await reqJson(baseUrl, 'POST', '/api/monthly-closing/adjustments', foxAdminToken, {
      userId: seller1Id,
      type: 'BONUS',
      category: 'GOAL_BONUS',
      description: 'Premiacao de meta do ciclo',
      amount: 50,
    });
    assert.equal(bonusRes.status, 201);

    // Tentar fechar o mês com a Multa ainda sem assinatura -> BLOQUEADO 409!
    const blockedClose = await reqJson(baseUrl, 'POST', '/api/monthly-closing/close', foxAdminToken, {
      userId: seller1Id,
    });
    assert.equal(blockedClose.status, 409);
    assert.equal(blockedClose.body.code, 'UNSIGNED_ADJUSTMENTS_PENDING');

    // Funcionário vê pendência de assinatura e assina a Multa -> gera PDF da Multa para ambas as partes!
    const pendingRes = await reqJson(baseUrl, 'GET', '/api/monthly-closing/pending-signatures', seller1Token);
    assert.equal(pendingRes.status, 200);
    assert.equal(pendingRes.body.pendingAdjustments.length, 1);

    const signFine = await reqJson(
      baseUrl,
      'POST',
      `/api/monthly-closing/adjustments/${fineRes.body.adjustment.id}/sign`,
      seller1Token,
      { signatureBase64: FAKE_SIG_BASE64 }
    );
    assert.equal(signFine.status, 200);
    assert.equal(signFine.body.adjustment.status, 'SIGNED');
    assert.ok(signFine.body.adjustment.pdfDocumentId, 'Multa assinada deve gerar PDF 365 dias');

    // Agora fecha o ciclo mensal do Vendedor 1 com sucesso!
    const closeRes = await reqJson(baseUrl, 'POST', '/api/monthly-closing/close', foxAdminToken, {
      userId: seller1Id,
      notes: 'Acerto mensal confirmado com aval do Admin',
    });
    assert.equal(closeRes.status, 201, `Esperado 201 no fechamento mensal: ${JSON.stringify(closeRes.body)}`);
    assert.equal(closeRes.body.closing.grossCommissionCents, 37500);
    assert.equal(closeRes.body.closing.bonusesCents, 5000);
    assert.equal(closeRes.body.closing.advancesDeductedCents, 15000);
    assert.equal(closeRes.body.closing.extraDeductionsCents, 12500);
    assert.equal(closeRes.body.closing.netPayoutCents, 15000);
    assert.equal(closeRes.body.closing.carryoverDebtCents, 0);
    assert.ok(closeRes.body.closing.pdfDocumentId, 'Fechamento mensal deve gerar PDF consolidado 365 dias');
  });

  it('4. Saldo Devedor Negativo (Vales > Comissão) + Abatimento/Quitação pelo Admin + Cofre de PDFs com filtro por data e autoexclusão 365d', async () => {
    // Vendedor 2 tem R$ 400 de venda -> R$ 100 (10000 cents) de comissão.
    // Lança vale presencial assinado de R$ 350 (35000 cents) -> Saldo esperado ao fechar: -R$ 250 (25000 cents devedor)!
    const advS2 = await reqJson(baseUrl, 'POST', '/api/advances', foxAdminToken, {
      userId: seller2Id,
      amount: 350,
      category: 'SALARY_ADVANCE',
      signatureBase64: FAKE_SIG_BASE64,
      notes: 'Vale maior que a comissao do mes',
    });
    assert.equal(advS2.status, 201);
    assert.ok(advS2.body.entry.pdfDocumentId);

    const closeS2 = await reqJson(baseUrl, 'POST', '/api/monthly-closing/close', foxAdminToken, {
      userId: seller2Id,
    });
    assert.equal(closeS2.status, 201);
    assert.equal(closeS2.body.closing.grossCommissionCents, 10000);
    assert.equal(closeS2.body.closing.advancesDeductedCents, 10000);
    assert.equal(closeS2.body.closing.netPayoutCents, 0);
    assert.equal(closeS2.body.closing.carryoverDebtCents, 25000);

    // Admin quita os R$ 250,00 de saldo devedor remanescente (descontado em folha) -> zera dívida e gera PDF de quitação!
    const settleS2 = await reqJson(baseUrl, 'POST', '/api/advances/settle', foxAdminToken, {
      userId: seller2Id,
      amount: 250,
      category: 'SALARY_PAYROLL_DEDUCTION',
      notes: 'Quitado integralmente na folha salarial',
    });
    assert.equal(settleS2.status, 201);
    assert.equal(settleS2.body.remainingOpenCents, 0);
    assert.ok(settleS2.body.entry.pdfDocumentId);

    // Consultar Cofre de PDFs com filtro por data (Admin vê todos; Vendedor 1 vê apenas os dele)
    const todayYmd = new Date(Date.now() - 3 * 3600 * 1000).toISOString().slice(0, 10);
    const adminPdfs = await reqJson(
      baseUrl,
      'GET',
      `/api/monthly-closing/pdfs?startDate=2020-01-01&endDate=2035-12-31`,
      foxAdminToken
    );
    assert.equal(adminPdfs.status, 200);
    assert.equal(adminPdfs.body.retentionDays, 365);
    assert.ok(adminPdfs.body.documents.length >= 6, `Esperado >= 6 PDFs arquivados, recebeu ${adminPdfs.body.documents.length}`);

    const s1Pdfs = await reqJson(
      baseUrl,
      'GET',
      `/api/monthly-closing/pdfs?startDate=${todayYmd}&endDate=2035-12-31`,
      seller1Token
    );
    assert.equal(s1Pdfs.status, 200);
    assert.ok(s1Pdfs.body.documents.every((d: any) => d.userId === seller1Id));

    // Download de PDF real (%PDF-1.4) pelo próprio funcionário e bloqueio 403 para PDF de outro funcionário
    const s1DocId = s1Pdfs.body.documents[0].id;
    const dlOk = await reqJson(baseUrl, 'GET', `/api/monthly-closing/pdfs/${s1DocId}/download`, seller1Token);
    assert.equal(dlOk.status, 200);
    assert.equal(dlOk.headers['content-type'], 'application/pdf');
    assert.ok(dlOk.raw.subarray(0, 8).toString('latin1').startsWith('%PDF-1.4'));

    const s2DocId = settleS2.body.entry.pdfDocumentId;
    const dlForbidden = await reqJson(baseUrl, 'GET', `/api/monthly-closing/pdfs/${s2DocId}/download`, seller1Token);
    assert.equal(dlForbidden.status, 403);

    // Simular documento expirado (> 365 dias) e validar autoexclusão via purgeExpiredFinancialPdfs
    const expiredPdf = await prisma.storedFinancialPdf.create({
      data: {
        companyId: foxCompanyId,
        userId: seller1Id,
        documentType: 'ADVANCE_RECEIPT',
        title: 'PDF Expirado Ha Mais De 365 Dias',
        employeeName: 'Mauricio Fox',
        referenceDate: new Date(Date.now() - 370 * 86400000),
        pdfBase64: Buffer.from('%PDF-1.4\n%%EOF').toString('base64'),
        sizeBytes: 15,
        expiresAt: new Date(Date.now() - 5 * 86400000),
      },
    });
    const purgeResult = await purgeExpiredFinancialPdfs(new Date());
    assert.ok(purgeResult.deletedCount >= 1);
    const gone = await prisma.storedFinancialPdf.findUnique({ where: { id: expiredPdf.id } });
    assert.equal(gone, null, 'PDF expirado > 365 dias deve ser autoexcluído');
    const stillValid = await prisma.storedFinancialPdf.findUnique({ where: { id: s1DocId } });
    assert.ok(stillValid, 'PDF dentro dos 365 dias deve permanecer preservado');
  });
});
