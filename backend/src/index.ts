import express from 'express';
import cors from 'cors';
import dotenv from 'dotenv';
import path from 'path';
import fs from 'fs';
import { spawnSync } from 'child_process';
import crypto from 'crypto';

const isTestRuntime =
  process.env.NODE_ENV === 'test' ||
  Boolean(process.env.NODE_TEST_CONTEXT) ||
  process.argv.some((arg) => arg.includes('--test') || arg.endsWith('.test.ts') || arg.endsWith('.spec.ts'));

if (isTestRuntime) {
  process.env.NODE_ENV = 'test';
  process.env.DISABLE_CRON = 'true';
  if (!process.env.EXTERNAL_SERVICES_DISABLED) {
    process.env.EXTERNAL_SERVICES_DISABLED = 'true';
  }
  const envTestLocalPath = path.resolve(__dirname, '../.env.test.local');
  if (fs.existsSync(envTestLocalPath)) {
    dotenv.config({ path: envTestLocalPath, override: true });
  }
}

dotenv.config();

function assertRequiredEnv() {
  const missing: string[] = [];
  if (!process.env.DATABASE_URL || process.env.DATABASE_URL.trim() === '') {
    missing.push('DATABASE_URL');
  }
  if (!process.env.JWT_SECRET || process.env.JWT_SECRET.trim() === '') {
    missing.push('JWT_SECRET');
  }
  if (missing.length > 0) {
    console.error(`🛑 [FATAL STARTUP ERROR] As seguintes variáveis de ambiente obrigatórias estão ausentes: ${missing.join(', ')}`);
    if (process.env.NODE_ENV !== 'test') {
      process.exit(1);
    }
  }

  const vaultMasterKey = process.env.INTEGRATION_MASTER_KEY;
  if (!vaultMasterKey || vaultMasterKey.trim().length < 32) {
    console.warn(
      '⚠️ [STARTUP WARNING] INTEGRATION_MASTER_KEY está ausente ou possui menos de 32 caracteres. O servidor iniciará normalmente, mas o cofre de integrações (Vault) retornará HTTP 503 (VAULT_NOT_CONFIGURED) até sua configuração no servidor.'
    );
  }
}

assertRequiredEnv();

const app = express();
const port = process.env.PORT || 3000;

// Configurar trust proxy para Render/Reverse Proxies (permite obter IP real do cliente com segurança)
app.set('trust proxy', 1);

import { requestLogger } from './middleware/requestLogger';
import {
  securityHeaders,
  generalApiLimiter,
  publicEndpointLimiter,
  centralErrorHandler,
} from './middleware/securityMiddleware';
import { authenticateToken } from './middleware/authMiddleware';
import { isExternalServicesDisabled } from './utils/externalServices';
import { initDatabaseClassification } from './utils/initDatabaseClassification';
import { disconnectPrisma } from './services/prisma';
import {
  getPublicBuyerConfirmationPrompt,
  submitPublicBuyerConfirmation,
  renderPublicBuyerConfirmationHtml,
  sanitizePublicBuyerConfirmationError,
} from './services/buyerConfirmationService';

app.use(securityHeaders);
app.use(requestLogger);
app.use(generalApiLimiter);

// Configuração de CORS por allowlist
const allowedOrigins = process.env.ALLOWED_ORIGINS
  ? process.env.ALLOWED_ORIGINS.split(',').map((o) => o.trim())
  : [
      'http://localhost:3000',
      'http://localhost:5173',
      'http://127.0.0.1:3000',
      'http://127.0.0.1:5173',
      'https://selectphoto-k1ac.onrender.com',
    ];

app.use(
  cors({
    origin: (origin, callback) => {
      // Requisições mobile nativas, curl ou server-to-server não possuem cabeçalho Origin
      if (!origin) return callback(null, true);
      if (allowedOrigins.includes(origin) || (process.env.NODE_ENV !== 'production' && origin.startsWith('http://localhost:'))) {
        return callback(null, true);
      }
      return callback(new Error('Bloqueado por CORS: Origem não autorizada.'));
    },
    credentials: true,
  })
);

// Limite JSON padrão de 2MB para proteção contra DoS/OOM.
// Rotas autenticadas que transmitem lotes de fichas / assinaturas base64 recebem parser maior
// SOMENTE após autenticação JWT (evitando tanto bloqueio 413 quanto OOM pré-autenticação).
const defaultJsonParser = express.json({ limit: '2mb' });
const largeJson50mbParser = express.json({ limit: '50mb' });
const largeJson20mbParser = express.json({ limit: '20mb' });

function authenticatedLargeJson(
  largeParser: express.RequestHandler,
  isPublicSubpath?: (path: string) => boolean
): express.RequestHandler {
  return (req, res, next) => {
    if (isPublicSubpath && isPublicSubpath(req.path)) {
      defaultJsonParser(req, res, next);
      return;
    }
    const contentLength = Number(req.headers['content-length'] || 0);
    if (contentLength > 2 * 1024 * 1024 || req.headers['transfer-encoding']) {
      authenticateToken(req as any, res, (authErr?: any) => {
        if (authErr) return next(authErr);
        if (res.headersSent) return;
        largeParser(req, res, next);
      });
      return;
    }
    defaultJsonParser(req, res, next);
  };
}

app.get('/health', (req, res) => {
  res.json({
    status: 'ok',
    version: '1.0.8',
    commit: process.env.RENDER_GIT_COMMIT || process.env.GIT_COMMIT || 'unknown',
    timestamp: new Date().toISOString(),
    uptimeSeconds: Math.floor(process.uptime()),
    memoryUsageMb: Math.round(process.memoryUsage().rss / (1024 * 1024)),
    externalServicesDisabled: isExternalServicesDisabled(),
  });
});

import authRoutes from './routes/auth';
import teamRoutes from './routes/teams';
import userRoutes from './routes/users';
import clientRoutes from './routes/clients';
import salesRoutes from './routes/sales';
import uploadRoutes from './routes/upload';
import fleetRoutes from './routes/fleet';
import financeRoutes from './routes/finance';
import costsRoutes from './routes/costs';
import eventsRoutes from './routes/events';
import superadminRoutes from './routes/superadmin';
import appRoutes from './routes/app';
import closingRoutes from './routes/closing';
import stockRoutes from './routes/stock';
import booksRoutes from './routes/books';
import notificationsRoutes from './routes/notifications';
import backupRouter from './routes/backup';
import editRequestsRoutes from './routes/editRequests';
import quotesRoutes from './routes/quotes';
import appointmentsRoutes from './routes/appointments';
import statsRoutes from './routes/stats';
import creditRoutes from './routes/credit';
import ownerRoutes from './routes/owner';
import ownerBillingRoutes from './routes/ownerBilling';
import integrationsRoutes from './routes/integrations';
import supportRoutes from './routes/support';
import ownerSupportRoutes from './routes/ownerSupport';
import companyIntegrationsRoutes from './routes/companyIntegrations';
import companyOperationalConfigRoutes from './routes/companyOperationalConfig';
import advancesRoutes from './routes/advances';
import monthlyStaffClosingRoutes from './routes/monthlyStaffClosing';
import { initWarrantyCron } from './jobs/warrantyCron';
import { initBackupCron } from './jobs/backupCron';
import { initAsaasQueueCron } from './jobs/asaasQueueCron';
import { initMonthlyCreditClosingCron } from './jobs/monthlyCreditClosingCron';

// Limite JSON aumentado (50MB/20MB) apenas após autenticação JWT nas rotas de lote/base64
app.use('/api/clients', authenticatedLargeJson(largeJson50mbParser), clientRoutes);
app.use('/api/sales', authenticatedLargeJson(largeJson50mbParser, (p) => p.startsWith('/public/')), salesRoutes);
app.use('/api/credit', authenticatedLargeJson(largeJson20mbParser, (p) => p.startsWith('/webhooks/')), creditRoutes);
app.use('/api/advances', authenticatedLargeJson(largeJson20mbParser), advancesRoutes);
app.use('/api/monthly-closing', authenticatedLargeJson(largeJson20mbParser), monthlyStaffClosingRoutes);

// Parser padrão de 2MB para todas as demais rotas
app.use(defaultJsonParser);

app.use('/api/auth', authRoutes);
app.use('/api/teams', teamRoutes);
app.use('/api/users', userRoutes);
app.use('/api/upload', uploadRoutes);
app.use('/api/fleet', fleetRoutes);
app.use('/api/finance', financeRoutes);
app.use('/api/costs', costsRoutes);
app.use('/api/events', eventsRoutes);
app.use('/api/superadmin', superadminRoutes);
app.use('/api/app', appRoutes);
app.use('/api/closing', closingRoutes);
app.use('/api/stock', stockRoutes);
app.use('/api/books', booksRoutes);
app.use('/api/notifications', notificationsRoutes);
app.use('/api/backup', backupRouter);
app.use('/api/edit-requests', editRequestsRoutes);
app.use('/api/quotes', quotesRoutes);
app.use('/api/appointments', appointmentsRoutes);
app.use('/api/stats', statsRoutes);
app.use('/api/owner/integrations', integrationsRoutes);
app.use('/api/integrations', integrationsRoutes);
app.use('/api/company/integrations', companyIntegrationsRoutes);
app.use('/api/company', companyOperationalConfigRoutes);
app.use('/api/owner', ownerBillingRoutes);
app.use('/api/owner', ownerRoutes);
app.use('/api/support', supportRoutes);
app.use('/api/owner/support', ownerSupportRoutes);
// Compatibilidade retroativa para rotas legadas sob /api/owner/{continuity,tickets,metrics,operational-metrics,alerts,internal-alerts,grants}
// sem interceptar 404s de outros caminhos /api/owner/* com 403 FORBIDDEN_CAPABILITY
app.use('/api/owner', (req, res, next) => {
  if (/^\/(continuity|tickets|metrics|operational-metrics|alerts|internal-alerts|grants)(\/|$)/.test(req.path)) {
    ownerSupportRoutes(req, res, next);
    return;
  }
  next();
});

// Redirecionamentos diretos de conformidade pública (Google Play Data Safety e Apple App Store)
app.get('/account-deletion-info', (_req, res) => {
  res.redirect('/legal/account-deletion.html');
});
app.get('/privacy-policy', (_req, res) => {
  res.redirect('/legal/privacy.html');
});

// Servir páginas estáticas de conformidade jurídica para lojas (Google Play & App Store)
app.use('/legal', express.static(path.join(__dirname, '../public/legal')));

// Página pública web de conferência de compra pelo cliente (Etapa 1 QR Code)
app.get('/confirmar-compra/:token', publicEndpointLimiter, async (req, res) => {
  const token = String(req.params.token || '');
  const scriptNonce = crypto.randomBytes(16).toString('base64');
  res.setHeader(
    'Content-Security-Policy',
    `default-src 'self'; img-src 'self' data: https:; style-src 'self' 'unsafe-inline'; script-src 'nonce-${scriptNonce}'; connect-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'self'`
  );
  try {
    const prompt = await getPublicBuyerConfirmationPrompt(token);
    const html = renderPublicBuyerConfirmationHtml({ token, prompt, scriptNonce });
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.send(html);
  } catch (err: any) {
    const safeErr = sanitizePublicBuyerConfirmationError(err);
    const html = renderPublicBuyerConfirmationHtml({
      token,
      errorMessage: safeErr.message,
      errorCode: safeErr.code,
      scriptNonce,
    });
    res.status(safeErr.status).setHeader('Content-Type', 'text/html; charset=utf-8').send(html);
  }
});

// Envio web direto de conferência de compra pelo cliente
app.post('/confirmar-compra/:token', publicEndpointLimiter, async (req, res) => {
  const token = String(req.params.token || '');
  try {
    const result = await submitPublicBuyerConfirmation({
      rawToken: token,
      ...req.body,
      deviceFingerprint: req.body.deviceFingerprint || req.body.fingerprint,
      ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
      userAgent: req.get('user-agent') || null,
      acceptLanguage: req.get('accept-language') || null,
    });
    res.json(result);
  } catch (err: any) {
    const safeErr = sanitizePublicBuyerConfirmationError(err);
    res.status(safeErr.status).json({
      error: safeErr.message,
      code: safeErr.code,
    });
  }
});

app.use(centralErrorHandler);

let server: any = null;
let isShuttingDown = false;
let schedulersStarted = false;

export function startBackgroundSchedulers() {
  if (schedulersStarted) return;
  if (
    process.env.DISABLE_CRON === 'true' ||
    process.env.NODE_ENV === 'test' ||
    isTestRuntime ||
    isExternalServicesDisabled()
  ) {
    return;
  }
  schedulersStarted = true;
  initWarrantyCron();
  initBackupCron();
  initAsaasQueueCron();
  initMonthlyCreditClosingCron();
}

export function startHttpServer() {
  if (server) return server;
  const host = isExternalServicesDisabled() ? '127.0.0.1' : (process.env.HOST || '0.0.0.0');
  server = app.listen(Number(port), host, () => {
    console.log(`Server running on http://${host}:${port}`);
    initDatabaseClassification().catch((err) => {
      console.warn('⚠️ Falha ao inicializar classificação de empresas:', err);
    });
  });
  return server;
}

export async function closeHttpServerAndConnections() {
  if (server) {
    await new Promise<void>((resolve) => {
      try {
        if (typeof server.closeAllConnections === 'function') {
          server.closeAllConnections();
        }
        server.close(() => resolve());
      } catch (_) {
        resolve();
      }
    });
    server = null;
  }
  await disconnectPrisma();
}

export async function gracefulShutdown(signal: string) {
  if (isShuttingDown) return;
  isShuttingDown = true;
  console.log(`🛑 [SHUTDOWN] Recebido sinal ${signal}. Fechando servidor HTTP e liberando conexões...`);

  if (server) {
    server.close(async (err: any) => {
      if (err) {
        console.error('⚠️ [SHUTDOWN] Erro ao fechar servidor HTTP:', err);
      } else {
        console.log('✅ [SHUTDOWN] Servidor HTTP encerrado com sucesso.');
      }
      try {
        await disconnectPrisma();
        console.log('✅ [SHUTDOWN] Conexões do banco de dados liberadas.');
      } catch (dbErr) {
        console.error('⚠️ [SHUTDOWN] Erro ao desconectar Prisma:', dbErr);
      }
      if (process.env.NODE_ENV !== 'test') {
        process.exit(0);
      }
    });

    // Timeout de segurança de 10s caso conexões HTTP permaneçam abertas
    setTimeout(async () => {
      console.warn('⚠️ [SHUTDOWN] Forçando encerramento após timeout de 10s.');
      try {
        await disconnectPrisma();
      } catch (_) {}
      if (process.env.NODE_ENV !== 'test') {
        process.exit(0);
      }
    }, 10000).unref();
  } else {
    try {
      await disconnectPrisma();
    } catch (_) {}
    if (process.env.NODE_ENV !== 'test') {
      process.exit(0);
    }
  }
}

export function runProductionMigrationsOnStartup() {
  const isProdOrRender =
    process.env.NODE_ENV === 'production' ||
    process.env.RENDER === 'true' ||
    Boolean(process.env.RENDER_GIT_COMMIT);

  if (
    !isProdOrRender ||
    process.env.npm_lifecycle_event === 'start' ||
    process.env.SKIP_STARTUP_MIGRATIONS === 'true'
  ) {
    return;
  }

  const backendRoot = path.resolve(__dirname, '..');
  const prismaCli = path.join(backendRoot, 'node_modules', 'prisma', 'build', 'index.js');
  console.log('🔄 [STARTUP] Executando npx prisma migrate deploy antes de iniciar o servidor...');
  const result = fs.existsSync(prismaCli)
    ? spawnSync(process.execPath, [prismaCli, 'migrate', 'deploy'], {
        cwd: backendRoot,
        env: process.env,
        stdio: 'inherit',
        windowsHide: true,
      })
    : spawnSync(process.platform === 'win32' ? 'npx.cmd' : 'npx', ['prisma', 'migrate', 'deploy'], {
        cwd: backendRoot,
        env: process.env,
        stdio: 'inherit',
        windowsHide: true,
      });

  if (result.error || result.status !== 0) {
    console.error(
      '🛑 [FATAL STARTUP ERROR] Falha ao aplicar migrações pendentes do Prisma:',
      result.error?.message || `exit code ${result.status}`
    );
    process.exit(result.status || 1);
  }
  console.log('✅ [STARTUP] Migrações do Prisma verificadas/aplicadas com sucesso.');
}

if (require.main === module && !isTestRuntime && process.env.NODE_ENV !== 'test') {
  runProductionMigrationsOnStartup();
  process.on('SIGTERM', () => gracefulShutdown('SIGTERM'));
  process.on('SIGINT', () => gracefulShutdown('SIGINT'));
  startBackgroundSchedulers();
  startHttpServer();
}

process.on('beforeExit', async () => {
  try {
    await disconnectPrisma();
  } catch (_) {}
});

export { app };
export default app;
