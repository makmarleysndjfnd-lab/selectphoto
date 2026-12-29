import { Router, Response } from 'express';
import { prisma, getPrisma, PrismaClient, Prisma } from '../services/prisma';
import crypto from 'crypto';
import bcrypt from 'bcrypt';
import {
  authenticateToken,
  requireCapability,
  requireStepUpAuth,
  AuthRequest,
} from '../middleware/authMiddleware';
import { loginRateLimiter } from '../middleware/securityMiddleware';
import { recordOperationalAuditEvent } from '../services/operationalAuditService';
import { isConfirmedTestCompany } from '../constants/companyClassification';
import {
  getTestDemoCleanupPreview,
  purgeTestDemoCompany,
  purgeTestDemoCompaniesBatch,
} from '../services/companyPurgeService';
import {
  CompanyFeaturesValidationError,
  getCompanyFeatureCatalogPayload,
  invalidateCompanyFeaturesCache,
  MONTHLY_COMMISSION_OPERATIONAL_DEFAULTS,
  normalizeAndValidateCompanyFeatures,
  resolveCompanyFeatures,
} from '../services/companyFeaturesService';
import {
  DEFAULT_COMPANY_OPERATIONAL_CONFIG,
  extractOperationalRegimePayload,
  normalizeCompanyOperationalConfigValues,
  upsertCompanyOperationalConfig,
} from '../services/companyOperationalConfigService';
import {
  createCompanyAdmin,
  createInitialCompanyAdminTx,
  deleteCompanyAdmin,
  getCompaniesAdminSummaries,
  listCompanyAdmins,
  updateCompanyAdmin,
  validateInitialAdminInput,
} from '../services/companyAdminManagementService';

const router = Router();


// ── Helpers ─────────────────────────────────────────────────────────────────

async function logContractAudit(data: {
  companyId?: string | null;
  action: string;
  authorUserId: string;
  authorName: string;
  details: Record<string, any>;
  reason?: string | null;
  req: AuthRequest;
}) {
  try {
    const prisma = getPrisma();
    await prisma.contractAuditEvent.create({
      data: {
        companyId: data.companyId || null,
        action: data.action,
        authorUserId: data.authorUserId,
        authorName: data.authorName,
        details: JSON.stringify(data.details),
        reason: data.reason || null,
        ipAddress: (data.req.ip || data.req.socket.remoteAddress || 'unknown').substring(0, 45),
        userAgent: (data.req.headers['user-agent'] || 'unknown').substring(0, 255),
      },
    });
    await recordOperationalAuditEvent(
      {
        companyId: data.companyId || null,
        category: 'CONTRACT',
        action: data.action,
        entityType: 'COMPANY_CONTRACT',
        entityReference: data.companyId ? `CMP-${data.companyId.slice(0, 8)}` : 'PLATFORM',
        entityId: data.companyId || null,
        previousValues: data.details?.previous ? (data.details.previous as Record<string, unknown>) : null,
        newValues: data.details,
        reason: data.reason || null,
        authorUserId: data.authorUserId,
        authorName: data.authorName,
        authorRole: data.req.user?.role || 'OWNER',
        ipAddress: (data.req.ip || data.req.socket?.remoteAddress || null) as string | null,
      },
      prisma
    );
  } catch (err) {
    console.error('Falha ao registrar log de auditoria contratual:', err);
  }
}

// ── 1. Step-Up Authentication ────────────────────────────────────────────────

router.post('/auth/step-up', loginRateLimiter, authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    if (!userId) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    if (req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Acesso restrito à Central do Proprietário.' });
    }

    const { password, reason } = req.body;
    if (!password || typeof password !== 'string') {
      return res.status(400).json({ error: 'Senha é obrigatória para autenticação reforçada.' });
    }

    const prisma = getPrisma();
    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, name: true, password: true },
    });

    if (!user || !user.password) {
      return res.status(401).json({ error: 'Usuário não encontrado ou sem senha cadastrada.' });
    }

    const valid = await bcrypt.compare(password, user.password);
    if (!valid) {
      return res.status(403).json({ error: 'Senha incorreta. Reautenticação reforçada negada.' });
    }

    // Gerar token de step-up temporário (10 minutos)
    const rawToken = crypto.randomBytes(32).toString('hex');
    const tokenHash = crypto.createHash('sha256').update(rawToken).digest('hex');
    const expiresAt = new Date(Date.now() + 10 * 60 * 1000);

    await prisma.stepUpSession.create({
      data: {
        userId,
        tokenHash,
        expiresAt,
      },
    });

    await logContractAudit({
      action: 'STEP_UP_AUTHENTICATED',
      authorUserId: user.id,
      authorName: user.name,
      details: { expiresAt: expiresAt.toISOString(), reason: reason || 'Acesso a ação sensível' },
      reason: reason || 'Sessão reforçada iniciada',
      req,
    });

    res.json({
      success: true,
      stepUpToken: rawToken,
      token: rawToken,
      expiresAt: expiresAt.toISOString(),
      expiresInSeconds: 600,
      message: 'Reautenticação reforçada confirmada com validade de 10 minutos.',
    });
  } catch (error) {
    console.error('Erro no step-up auth:', error);
    res.status(500).json({ error: 'Erro interno ao processar reautenticação reforçada.' });
  }
});

router.post('/auth/step-up/revoke', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    const token = req.headers['x-step-up-token'] as string | undefined;

    if (userId && token) {
      const tokenHash = crypto.createHash('sha256').update(token.trim()).digest('hex');
      const prisma = getPrisma();
      await prisma.stepUpSession.updateMany({
        where: { userId, tokenHash, revokedAt: null },
        data: { revokedAt: new Date() },
      });
    }

    res.json({ success: true, message: 'Sessão reforçada revogada com sucesso.' });
  } catch (error) {
    console.error('Erro ao revogar step-up:', error);
    res.status(500).json({ error: 'Erro ao revogar sessão.' });
  }
});

// ── 2. Perfil e Capacidades do Proprietário ──────────────────────────────────

router.get('/profile', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    if (!userId || req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Acesso restrito à Central do Proprietário.' });
    }

    const prisma = getPrisma();
    const capabilities = await prisma.ownerCapability.findMany({
      where: { userId },
      select: { capability: true, createdAt: true },
    });

    res.json({
      user: {
        id: req.user.id,
        name: req.user.name,
        role: req.user.role,
      },
      capabilities: capabilities.map((c) => c.capability),
      hasFinanceCapability: capabilities.some((c) => c.capability === 'PLATFORM_FINANCE'),
      hasContractCapability: capabilities.some((c) => c.capability === 'CONTRACT_MANAGEMENT'),
      hasIntegrationCapability: capabilities.some((c) => c.capability === 'INTEGRATION_CONFIG'),
      hasSupportCapability: capabilities.some((c) => c.capability === 'TECHNICAL_SUPPORT'),
    });
  } catch (error) {
    console.error('Erro ao carregar perfil do proprietário:', error);
    res.status(500).json({ error: 'Erro interno ao carregar perfil.' });
  }
});

// ── 2B. Catálogo de Módulos Personalizáveis por Empresa ──────────────────────

router.get('/feature-catalog', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    if (req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Acesso restrito à Central do Proprietário.' });
    }
    return res.json(getCompanyFeatureCatalogPayload());
  } catch (error) {
    console.error('Erro ao carregar catálogo de módulos:', error);
    return res.status(500).json({ error: 'Erro interno ao carregar catálogo de módulos.' });
  }
});

// ── 3. Empresas e Gestão Contratual ──────────────────────────────────────────

// Listar empresas com metadados contratuais e taxas vigentes
router.get(
  '/companies',
  authenticateToken,
  requireCapability(['CONTRACT_MANAGEMENT', 'PLATFORM_FINANCE']),
  async (req: AuthRequest, res: Response) => {
    try {
      const prisma = getPrisma();
      const statusFilter = req.query.status as string | undefined;
      const search = req.query.search as string | undefined;
      const classificationFilter = (req.query.classification || req.query.scope) as string | undefined;

      const where: Prisma.CompanyWhereInput = {};
      if (statusFilter && statusFilter !== 'ALL') {
        where.status = statusFilter;
      }
      if (classificationFilter === 'TEST_DEMO') {
        where.classification = 'TEST_DEMO';
      } else if (classificationFilter === 'ALL') {
        // Sem restrição de classificação: retorna operacionais e testes
      } else {
        // Padrão canônico de segurança: apenas empresas operacionais
        where.classification = 'OPERATIONAL';
      }
      if (search && search.trim().length > 0) {
        where.OR = [
          { name: { contains: search.trim(), mode: 'insensitive' } },
          { legalName: { contains: search.trim(), mode: 'insensitive' } },
          { cnpj: { contains: search.trim() } },
          { adminContactName: { contains: search.trim(), mode: 'insensitive' } },
        ];
      }

      const companies = await prisma.company.findMany({
        where,
        include: {
          _count: {
            select: { users: true },
          },
          platformRates: {
            orderBy: { version: 'desc' },
            take: 1, // Taxa mais recente
          },
          integrations: {
            select: {
              category: true,
              provider: true,
              scope: true,
              status: true,
              environment: true,
              secretMasked: true,
              lastValidatedAt: true,
              lastValidationStatus: true,
            },
          },
          asaasConfig: {
            select: { mode: true },
          },
          operationalConfig: true,
        },
        orderBy: { name: 'asc' },
      });

      const now = new Date();
      const adminSummaries = await getCompaniesAdminSummaries(companies.map((c) => c.id));

      const result = companies.map((c) => {
        const latestRate = c.platformRates[0] || null;
        const adminSummary = adminSummaries.get(c.id);
        const isCurrentlyEffective =
          latestRate &&
          new Date(latestRate.effectiveFrom) <= now &&
          (latestRate.effectiveTo === null || new Date(latestRate.effectiveTo) > now);

        const activeAsaas =
          c.integrations.find(
            (i) => i.category === 'PAYMENT_GATEWAY' && i.provider === 'ASAAS' && i.status === 'ACTIVE'
          ) ||
          c.integrations.find((i) => i.category === 'PAYMENT_GATEWAY' && i.provider === 'ASAAS') ||
          null;
        const activeGemini =
          c.integrations.find(
            (i) =>
              i.category === 'AI_RESEARCH' &&
              i.provider === 'GEMINI' &&
              i.status === 'ACTIVE' &&
              i.scope !== 'PLATFORM_SHARED'
          ) || null;
        const asaasConfigured =
          Boolean(activeAsaas && activeAsaas.status === 'ACTIVE') ||
          Boolean(c.asaasConfig && c.asaasConfig.mode !== 'DISABLED');
        const asaasEnv =
          activeAsaas?.environment ||
          (c.asaasConfig?.mode === 'PRODUCTION' ? 'PRODUCTION' : 'SANDBOX');
        const geminiConfigured =
          Boolean(c.geminiApiKeyEncrypted && c.geminiApiKeyIv && c.geminiApiKeyTag) ||
          Boolean(activeGemini);
        const feeBps = typeof c.platformFeeBps === 'number' ? c.platformFeeBps : 250;
        const commStatus = c.commercialStatus || c.status || 'ACTIVE';
        const resolvedFeatures = resolveCompanyFeatures(c.featureFlags, c.planPreset);

        return {
          id: c.id,
          name: c.name,
          cnpj: c.cnpj,
          legalName: c.legalName,
          tradeName: c.tradeName,
          status: c.status,
          commercialStatus: commStatus,
          commercialStatusReason: c.commercialStatusReason || null,
          platformFeeBps: feeBps,
          platformFeePercent: Number((feeBps / 100).toFixed(2)),
          classification: (c as any).classification || 'OPERATIONAL',
          isTestExample: (c as any).classification === 'TEST_DEMO' || isConfirmedTestCompany(c.id),
          planPreset: resolvedFeatures.planPreset,
          featureFlags: resolvedFeatures.features,
          companyFeatures: resolvedFeatures.features,
          soloMode: resolvedFeatures.soloMode,
          enabledFeaturesCount: resolvedFeatures.enabledCount,
          totalFeaturesCount: resolvedFeatures.totalCount,
          operationalRegime: (() => {
            const op = c.operationalConfig
              ? normalizeCompanyOperationalConfigValues(c.operationalConfig, false)
              : DEFAULT_COMPANY_OPERATIONAL_CONFIG;
            return {
              closingMode: op.closingMode,
              closingCycleDay: op.closingCycleDay,
              requireSaleReceiptPhoto: op.requireSaleReceiptPhoto,
              minBookSalePriceEnabled: op.minBookSalePriceEnabled,
              minBookSalePriceCents: op.minBookSalePriceCents,
              requireAdvanceSignature: op.requireAdvanceSignature,
              autoDeductAdvancesOnClosing: op.autoDeductAdvancesOnClosing,
              showMonthlyExtractToStaff: op.showMonthlyExtractToStaff,
              enableBaseSalaryField: op.enableBaseSalaryField,
            };
          })(),
          primaryAdmin: adminSummary?.primaryAdmin || null,
          primaryAdminName: adminSummary?.primaryAdminName || null,
          primaryAdminCpf: adminSummary?.primaryAdminCpf || null,
          primaryAdminEmail: adminSummary?.primaryAdminEmail || null,
          adminsCount: adminSummary?.adminsCount || 0,
          isActive: c.isActive,
          adminContactName: c.adminContactName,
          adminContactEmail: c.adminContactEmail,
          adminContactPhone: c.adminContactPhone,
          contractNotes: c.contractNotes,
          suspensionReason: c.suspensionReason,
          suspendedAt: c.suspendedAt,
          userCount: c._count.users,
          isRateConfigured: latestRate !== null,
          integrationsSummary: {
            asaas: {
              configured: asaasConfigured,
              environment: asaasEnv,
              maskedKey: activeAsaas?.secretMasked || null,
              connectionStatus: c.asaasConnectionStatus || (asaasConfigured ? 'PENDING' : 'UNCONFIGURED'),
              lastTestedAt: c.asaasLastTestedAt || null,
              connectionMessage: c.asaasConnectionMessage || null,
            },
            serasa: {
              configured: asaasConfigured,
              ready: asaasConfigured,
              environment: asaasEnv,
            },
            gemini: {
              configured: geminiConfigured,
              maskedKey: c.geminiApiKeyMasked || activeGemini?.secretMasked || null,
              connectionStatus: c.geminiConnectionStatus || (geminiConfigured ? 'PENDING' : 'UNCONFIGURED'),
              lastTestedAt: c.geminiLastTestedAt || null,
              connectionMessage: c.geminiConnectionMessage || null,
            },
            companyPix: {
              configured: Boolean(c.companyPixKey && c.companyPixKey.trim()),
              type: c.companyPixKeyType || null,
            },
          },
          currentRate: latestRate
            ? {
                id: latestRate.id,
                version: latestRate.version,
                ratePercentage: Number(latestRate.ratePercentage),
                effectiveFrom: latestRate.effectiveFrom,
                effectiveTo: latestRate.effectiveTo,
                reason: latestRate.reason,
                createdByName: latestRate.createdByName,
                isCurrentlyEffective,
              }
            : null,
          createdAt: c.createdAt,
          updatedAt: c.updatedAt,
        };
      });

      res.json(result);
    } catch (error) {
      console.error('Erro ao listar empresas na Central do Proprietário:', error);
      res.status(500).json({ error: 'Erro interno ao listar empresas.' });
    }
  }
);

// Pré-visualização de limpeza segura de empresas TEST_DEMO e candidatas legadas
router.get(
  '/companies/test-demo/cleanup-preview',
  authenticateToken,
  requireCapability(['CONTRACT_MANAGEMENT']),
  async (_req: AuthRequest, res: Response) => {
    try {
      const preview = await getTestDemoCleanupPreview();
      return res.json(preview);
    } catch (error: any) {
      console.error('Erro ao listar prévia de limpeza TEST_DEMO:', error);
      return res.status(error?.status || 500).json({
        error: error?.error || 'CLEANUP_PREVIEW_ERROR',
        message: error?.message || 'Erro ao gerar prévia de limpeza de empresas de teste.',
      });
    }
  }
);

// Exclusão definitiva em lote de empresas classificadas exclusivamente como TEST_DEMO
router.post(
  '/companies/test-demo/purge',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const companyIds = Array.isArray(req.body?.companyIds) ? req.body.companyIds : [];
      const result = await purgeTestDemoCompaniesBatch({
        companyIds,
        actorUserId: req.user!.id,
        actorName: req.user!.name || 'SuperAdmin',
        ipAddress: req.ip || null,
      });
      return res.json(result);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.error || 'PURGE_BLOCKED',
          message: error.message,
        });
      }
      console.error('Erro ao excluir empresas TEST_DEMO em lote:', error);
      return res.status(500).json({ error: 'Erro interno ao excluir empresas de teste.' });
    }
  }
);

// Exclusão definitiva individual de empresa classificada exclusivamente como TEST_DEMO
router.delete(
  '/companies/:id',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const result = await purgeTestDemoCompany({
        companyId: String(req.params.id || ''),
        actorUserId: req.user!.id,
        actorName: req.user!.name || 'SuperAdmin',
        ipAddress: req.ip || null,
      });
      return res.json(result);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({
          error: error.error || 'PURGE_BLOCKED',
          message: error.message,
        });
      }
      console.error('Erro ao excluir empresa TEST_DEMO:', error);
      return res.status(500).json({ error: 'Erro interno ao excluir empresa de teste.' });
    }
  }
);

// Detalhes completos da empresa (com histórico de taxas e auditoria)
router.get(
  '/companies/:id',
  authenticateToken,
  requireCapability(['CONTRACT_MANAGEMENT', 'PLATFORM_FINANCE']),
  async (req: AuthRequest, res: Response) => {
    try {
      const { id } = req.params;
      const prisma = getPrisma();

      const company = await prisma.company.findUnique({
        where: { id: id as string },
        include: {
          platformRates: {
            orderBy: { version: 'desc' },
          },
          contractAuditEvents: {
            orderBy: { createdAt: 'desc' },
            take: 20,
          },
          _count: {
            select: { users: true, sales: true },
          },
        },
      });

      if (!company) {
        return res.status(404).json({ error: 'Empresa não encontrada.' });
      }

      // Contagem de usuários por função (agregado seguro sem vazar PII)
      const userRolesCount = await prisma.user.groupBy({
        by: ['role'],
        where: { companyId: id as string, active: true },
        _count: { id: true },
      });

      const rolesSummary: Record<string, number> = {};
      userRolesCount.forEach((r) => {
        rolesSummary[r.role] = r._count.id;
      });

      const now = new Date();
      const currentRate =
        company.platformRates.find(
          (r) =>
            new Date(r.effectiveFrom) <= now &&
            (r.effectiveTo === null || new Date(r.effectiveTo) > now)
        ) || company.platformRates[0] || null;

      res.json({
        id: company.id,
        name: company.name,
        cnpj: company.cnpj,
        legalName: company.legalName,
        tradeName: company.tradeName,
        status: company.status,
        classification: (company as any).classification || 'OPERATIONAL',
        isTestExample: (company as any).classification === 'TEST_DEMO' || isConfirmedTestCompany(company.id),
        ...(() => {
          const rf = resolveCompanyFeatures(company.featureFlags, company.planPreset);
          return {
            planPreset: rf.planPreset,
            featureFlags: rf.features,
            companyFeatures: rf.features,
            soloMode: rf.soloMode,
            enabledFeaturesCount: rf.enabledCount,
            totalFeaturesCount: rf.totalCount,
          };
        })(),
        isActive: company.isActive,
        adminContactName: company.adminContactName,
        adminContactEmail: company.adminContactEmail,
        adminContactPhone: company.adminContactPhone,
        contractNotes: company.contractNotes,
        suspensionReason: company.suspensionReason,
        suspendedAt: company.suspendedAt,
        userCount: company._count.users,
        salesCount: company._count.sales,
        usersByRole: rolesSummary,
        isRateConfigured: company.platformRates.length > 0,
        currentRate: currentRate
          ? {
              id: currentRate.id,
              version: currentRate.version,
              ratePercentage: Number(currentRate.ratePercentage),
              effectiveFrom: currentRate.effectiveFrom,
              effectiveTo: currentRate.effectiveTo,
              reason: currentRate.reason,
              createdByName: currentRate.createdByName,
            }
          : null,
        rateHistory: company.platformRates.map((r) => ({
          id: r.id,
          version: r.version,
          ratePercentage: Number(r.ratePercentage),
          effectiveFrom: r.effectiveFrom,
          effectiveTo: r.effectiveTo,
          reason: r.reason,
          createdByName: r.createdByName,
          createdAt: r.createdAt,
        })),
        auditEvents: company.contractAuditEvents.map((a) => ({
          id: a.id,
          action: a.action,
          authorName: a.authorName,
          details: JSON.parse(a.details || '{}'),
          reason: a.reason,
          createdAt: a.createdAt,
        })),
        createdAt: company.createdAt,
        updatedAt: company.updatedAt,
      });
    } catch (error) {
      console.error('Erro ao buscar detalhes da empresa:', error);
      res.status(500).json({ error: 'Erro interno ao consultar detalhes da empresa.' });
    }
  }
);

// Cadastrar nova empresa com dados contratuais
router.post(
  '/companies',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const {
        name,
        cnpj,
        legalName,
        tradeName,
        adminContactName,
        adminContactEmail,
        adminContactPhone,
        contractNotes,
        planLimit,
        classification,
        planPreset,
        featureFlags,
        initialRatePercentage,
        initialRateReason,
        initialRateEffectiveFrom,
      } = req.body;

      if (!name || typeof name !== 'string' || name.trim().length === 0) {
        return res.status(400).json({ error: 'Nome da empresa é obrigatório.' });
      }

      const hasExplicitFeatures = planPreset !== undefined || featureFlags !== undefined;
      let normalizedFeatures = resolveCompanyFeatures(null, 'FULL');
      if (hasExplicitFeatures) {
        try {
          normalizedFeatures = normalizeAndValidateCompanyFeatures(featureFlags, planPreset);
        } catch (err) {
          if (err instanceof CompanyFeaturesValidationError) {
            return res.status(err.status).json({ error: err.message, code: err.code });
          }
          throw err;
        }
      }

      const prisma = getPrisma();

      if (cnpj && typeof cnpj === 'string' && cnpj.trim().length > 0) {
        const cleanCnpj = cnpj.replace(/\D/g, '');
        const existing = await prisma.company.findUnique({ where: { cnpj: cleanCnpj } });
        if (existing) {
          return res.status(409).json({ error: 'Já existe uma empresa cadastrada com este CNPJ.' });
        }
      }

      const normalizedClassification =
        classification === 'TEST_DEMO' || classification === 'OPERATIONAL'
          ? classification
          : 'OPERATIONAL';

      let validatedInitialAdmin = null;
      try {
        validatedInitialAdmin = await validateInitialAdminInput(req.body);
      } catch (adminErr: any) {
        if (adminErr?.status) {
          return res.status(adminErr.status).json({
            error: adminErr.message,
            ...(adminErr.code ? { code: adminErr.code } : {}),
          });
        }
        throw adminErr;
      }

      const { company, initialAdmin } = await prisma.$transaction(async (tx) => {
        const createdCompany = await tx.company.create({
          data: {
            name: name.trim(),
            cnpj: cnpj && cnpj.trim().length > 0 ? cnpj.replace(/\D/g, '') : null,
            legalName: legalName ? legalName.trim() : null,
            tradeName: tradeName ? tradeName.trim() : null,
            adminContactName: adminContactName
              ? adminContactName.trim()
              : (validatedInitialAdmin?.name || null),
            adminContactEmail: adminContactEmail
              ? adminContactEmail.trim().toLowerCase()
              : (validatedInitialAdmin?.email || null),
            adminContactPhone: adminContactPhone ? adminContactPhone.trim() : null,
            contractNotes: contractNotes ? contractNotes.trim() : null,
            planLimit: typeof planLimit === 'number' && planLimit > 0 ? planLimit : 500,
            platformFeeBps: initialRatePercentage !== undefined && initialRatePercentage !== null ? Math.round(Number(initialRatePercentage) * 100) : 250,
            classification: normalizedClassification,
            planPreset: normalizedFeatures.planPreset,
            featureFlags: hasExplicitFeatures
              ? (normalizedFeatures.features as unknown as Prisma.InputJsonValue)
              : Prisma.JsonNull,
            status: 'ACTIVE',
            commercialStatus: 'ACTIVE',
            isActive: true,
          },
        });

        const createdAdmin = validatedInitialAdmin
          ? await createInitialCompanyAdminTx(tx, createdCompany.id, validatedInitialAdmin)
          : null;

        return { company: createdCompany, initialAdmin: createdAdmin };
      });
      invalidateCompanyFeaturesCache(company.id);

      const explicitRegimePayload = extractOperationalRegimePayload(req.body);
      const shouldSeedOperationalConfig =
        explicitRegimePayload !== null || normalizedFeatures.planPreset === 'MONTHLY_COMMISSION';
      let savedOperationalRegime = null;
      if (shouldSeedOperationalConfig) {
        const mergedRegime = {
          ...(normalizedFeatures.planPreset === 'MONTHLY_COMMISSION'
            ? MONTHLY_COMMISSION_OPERATIONAL_DEFAULTS
            : {}),
          ...(explicitRegimePayload || {}),
        };
        const savedCfg = await upsertCompanyOperationalConfig({
          companyId: company.id,
          payload: mergedRegime,
          actorUserId: req.user!.id,
          actorName: req.user!.name || 'Proprietário',
          actorRole: req.user!.role || 'SUPER_ADMIN',
          ipAddress: req.ip || null,
        });
        savedOperationalRegime = {
          closingMode: savedCfg.closingMode,
          closingCycleDay: savedCfg.closingCycleDay,
          requireSaleReceiptPhoto: savedCfg.requireSaleReceiptPhoto,
          minBookSalePriceEnabled: savedCfg.minBookSalePriceEnabled,
          minBookSalePriceCents: savedCfg.minBookSalePriceCents,
          requireAdvanceSignature: savedCfg.requireAdvanceSignature,
          autoDeductAdvancesOnClosing: savedCfg.autoDeductAdvancesOnClosing,
          showMonthlyExtractToStaff: savedCfg.showMonthlyExtractToStaff,
          enableBaseSalaryField: savedCfg.enableBaseSalaryField,
        };
      }

      // Se informada taxa inicial contratada
      if (initialRatePercentage !== undefined && initialRatePercentage !== null) {
        const parsedRate = Number(initialRatePercentage);
        if (isNaN(parsedRate) || parsedRate < 0 || parsedRate > 100) {
          return res.status(400).json({ error: 'Taxa inicial deve ser um percentual entre 0 e 100%.' });
        }

        const effectiveFrom = initialRateEffectiveFrom ? new Date(initialRateEffectiveFrom) : new Date();
        await prisma.companyPlatformRate.create({
          data: {
            companyId: company.id,
            version: 1,
            ratePercentage: new Prisma.Decimal(parsedRate.toFixed(3)),
            effectiveFrom,
            effectiveTo: null,
            reason: initialRateReason && initialRateReason.trim().length > 0 ? initialRateReason.trim() : 'Taxa inicial de adesão contratual',
            createdByUserId: req.user!.id,
            createdByName: req.user!.name || 'Proprietário',
          },
        });
      }

      await logContractAudit({
        companyId: company.id,
        action: 'COMPANY_CREATED',
        authorUserId: req.user!.id,
        authorName: req.user!.name || 'Proprietário',
        details: {
          name: company.name,
          cnpj: company.cnpj,
          initialRate: initialRatePercentage,
          planPreset: normalizedFeatures.planPreset,
          soloMode: normalizedFeatures.soloMode,
          enabledFeaturesCount: normalizedFeatures.enabledCount,
          totalFeaturesCount: normalizedFeatures.totalCount,
        },
        reason: 'Cadastro inicial de empresa na Central do Proprietário',
        req,
      });

      res.status(201).json({
        ...company,
        planPreset: normalizedFeatures.planPreset,
        featureFlags: normalizedFeatures.features,
        companyFeatures: normalizedFeatures.features,
        soloMode: normalizedFeatures.soloMode,
        enabledFeaturesCount: normalizedFeatures.enabledCount,
        totalFeaturesCount: normalizedFeatures.totalCount,
        ...(savedOperationalRegime ? { operationalRegime: savedOperationalRegime } : {}),
        initialAdmin,
        primaryAdmin: initialAdmin
          ? {
              id: initialAdmin.id,
              name: initialAdmin.name,
              cpf: initialAdmin.cpf,
              email: initialAdmin.email,
              active: initialAdmin.active,
            }
          : null,
        primaryAdminName: initialAdmin?.name || null,
        primaryAdminCpf: initialAdmin?.cpf || null,
        primaryAdminEmail: initialAdmin?.email || null,
        adminsCount: initialAdmin ? 1 : 0,
      });
    } catch (error) {
      console.error('Erro ao cadastrar empresa:', error);
      res.status(500).json({ error: 'Erro interno ao cadastrar empresa.' });
    }
  }
);

// Atualizar dados contratuais e contato da empresa
router.put(
  '/companies/:id',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const { id } = req.params;
      const {
        name,
        cnpj,
        legalName,
        tradeName,
        adminContactName,
        adminContactEmail,
        adminContactPhone,
        contractNotes,
        planLimit,
        platformFeeBps,
        platformFeePercent,
        commercialStatus,
        commercialStatusReason,
        planPreset,
        featureFlags,
      } = req.body;

      const prisma = getPrisma();
      const existing = await prisma.company.findUnique({ where: { id: id as string } });
      if (!existing) {
        return res.status(404).json({ error: 'Empresa não encontrada.' });
      }

      const hasFeatureUpdate = planPreset !== undefined || featureFlags !== undefined;
      let nextResolvedFeatures = resolveCompanyFeatures(existing.featureFlags, existing.planPreset);
      if (hasFeatureUpdate) {
        try {
          nextResolvedFeatures = normalizeAndValidateCompanyFeatures(featureFlags, planPreset);
        } catch (err) {
          if (err instanceof CompanyFeaturesValidationError) {
            return res.status(err.status).json({ error: err.message, code: err.code });
          }
          throw err;
        }
      }

      const cleanCnpj = cnpj ? cnpj.replace(/\D/g, '') : null;
      if (cleanCnpj && cleanCnpj !== existing.cnpj) {
        const conflict = await prisma.company.findUnique({ where: { cnpj: cleanCnpj } });
        if (conflict) {
          return res.status(409).json({ error: 'Já existe outra empresa com este CNPJ.' });
        }
      }

      let nextFeeBps = existing.platformFeeBps;
      if (platformFeeBps !== undefined && platformFeeBps !== null && platformFeeBps !== '') {
        const parsed = Math.round(Number(platformFeeBps));
        if (!Number.isFinite(parsed) || parsed < 0 || parsed > 10000) {
          return res.status(400).json({ error: 'platformFeeBps deve estar entre 0 e 10000.' });
        }
        nextFeeBps = parsed;
      } else if (platformFeePercent !== undefined && platformFeePercent !== null && platformFeePercent !== '') {
        const parsedPct = Number(String(platformFeePercent).replace(',', '.'));
        if (!Number.isFinite(parsedPct) || parsedPct < 0 || parsedPct > 100) {
          return res.status(400).json({ error: 'Percentual da taxa Lumora deve estar entre 0 e 100%.' });
        }
        nextFeeBps = Math.round(parsedPct * 100);
      }

      let nextCommStatus = existing.commercialStatus || existing.status || 'ACTIVE';
      let nextCommReason = existing.commercialStatusReason;
      let nextStatus = existing.status;
      let nextIsActive = existing.isActive;
      if (commercialStatus !== undefined) {
        const upper = String(commercialStatus).toUpperCase();
        if (!['ACTIVE', 'WARNING', 'SUSPENDED'].includes(upper)) {
          return res.status(400).json({ error: 'commercialStatus deve ser ACTIVE, WARNING ou SUSPENDED.' });
        }
        nextCommStatus = upper;
        nextStatus = upper === 'SUSPENDED' ? 'SUSPENDED' : 'ACTIVE';
        nextIsActive = upper !== 'SUSPENDED';
        nextCommReason =
          upper === 'ACTIVE'
            ? null
            : typeof commercialStatusReason === 'string' && commercialStatusReason.trim()
              ? commercialStatusReason.trim()
              : existing.commercialStatusReason;
      }

      const updated = await prisma.company.update({
        where: { id: id as string },
        data: {
          name: name ? name.trim() : existing.name,
          cnpj: cleanCnpj,
          legalName: legalName !== undefined ? (legalName ? legalName.trim() : null) : existing.legalName,
          tradeName: tradeName !== undefined ? (tradeName ? tradeName.trim() : null) : existing.tradeName,
          adminContactName: adminContactName !== undefined ? (adminContactName ? adminContactName.trim() : null) : existing.adminContactName,
          adminContactEmail: adminContactEmail !== undefined ? (adminContactEmail ? adminContactEmail.trim().toLowerCase() : null) : existing.adminContactEmail,
          adminContactPhone: adminContactPhone !== undefined ? (adminContactPhone ? adminContactPhone.trim() : null) : existing.adminContactPhone,
          contractNotes: contractNotes !== undefined ? (contractNotes ? contractNotes.trim() : null) : existing.contractNotes,
          planLimit: typeof planLimit === 'number' && planLimit > 0 ? planLimit : existing.planLimit,
          platformFeeBps: nextFeeBps,
          commercialStatus: nextCommStatus,
          commercialStatusReason: nextCommReason,
          status: nextStatus,
          isActive: nextIsActive,
          ...(hasFeatureUpdate
            ? {
                planPreset: nextResolvedFeatures.planPreset,
                featureFlags: nextResolvedFeatures.features as unknown as Prisma.InputJsonValue,
              }
            : {}),
          ...(nextCommStatus === 'SUSPENDED'
            ? {
                suspensionReason: nextCommReason || 'Suspensão comercial',
                suspendedAt: existing.suspendedAt || new Date(),
                suspendedByUserId: req.user?.id || null,
              }
            : commercialStatus !== undefined
              ? { suspensionReason: null, suspendedAt: null, suspendedByUserId: null }
              : {}),
        },
      });

      if (nextFeeBps !== existing.platformFeeBps) {
        const latestRate = await prisma.companyPlatformRate.findFirst({
          where: { companyId: updated.id },
          orderBy: { version: 'desc' },
        });
        await prisma.companyPlatformRate.updateMany({
          where: { companyId: updated.id, effectiveTo: null },
          data: { effectiveTo: new Date() },
        });
        await prisma.companyPlatformRate.create({
          data: {
            companyId: updated.id,
            version: (latestRate?.version || 0) + 1,
            ratePercentage: new Prisma.Decimal((nextFeeBps / 100).toFixed(3)),
            effectiveFrom: new Date('2020-01-01T00:00:00.000Z'),
            effectiveTo: null,
            reason: 'Taxa Lumora ajustada na edição da empresa pelo SuperAdmin',
            createdByUserId: req.user!.id,
            createdByName: req.user!.name || 'Proprietário',
          },
        });
      }

      if (hasFeatureUpdate) {
        invalidateCompanyFeaturesCache(updated.id);
      }

      const explicitRegimeOnUpdate = extractOperationalRegimePayload(req.body);
      if (explicitRegimeOnUpdate) {
        await upsertCompanyOperationalConfig({
          companyId: updated.id,
          payload: explicitRegimeOnUpdate,
          actorUserId: req.user!.id,
          actorName: req.user!.name || 'Proprietário',
          actorRole: req.user!.role || 'SUPER_ADMIN',
          ipAddress: req.ip || null,
        });
      }

      let impactedActiveUsersCount = 0;
      if (hasFeatureUpdate) {
        if (!nextResolvedFeatures.features.funcionariosEquipes) {
          impactedActiveUsersCount = await prisma.user.count({
            where: {
              companyId: updated.id,
              active: true,
              role: { notIn: ['ADMIN', 'COMPANY_ADMIN', 'SUPER_ADMIN'] },
            },
          });
        } else if (!nextResolvedFeatures.features.moduloFotografo) {
          impactedActiveUsersCount = await prisma.user.count({
            where: {
              companyId: updated.id,
              active: true,
              role: 'PHOTOGRAPHER',
            },
          });
        }
      }

      await logContractAudit({
        companyId: updated.id,
        action: hasFeatureUpdate ? 'COMPANY_FEATURES_UPDATED' : 'COMPANY_UPDATED',
        authorUserId: req.user!.id,
        authorName: req.user!.name || 'Proprietário',
        details: {
          previous: existing,
          updated,
          planPreset: nextResolvedFeatures.planPreset,
          soloMode: nextResolvedFeatures.soloMode,
          enabledFeaturesCount: nextResolvedFeatures.enabledCount,
          impactedActiveUsersCount,
        },
        reason: hasFeatureUpdate
          ? 'Atualização cadastral e de módulos personalizáveis da empresa'
          : 'Atualização cadastral e contratual da empresa',
        req,
      });

      res.json({
        ...updated,
        planPreset: nextResolvedFeatures.planPreset,
        featureFlags: nextResolvedFeatures.features,
        companyFeatures: nextResolvedFeatures.features,
        soloMode: nextResolvedFeatures.soloMode,
        enabledFeaturesCount: nextResolvedFeatures.enabledCount,
        totalFeaturesCount: nextResolvedFeatures.totalCount,
        impactedActiveUsersCount,
      });
    } catch (error) {
      console.error('Erro ao atualizar empresa:', error);
      res.status(500).json({ error: 'Erro interno ao atualizar empresa.' });
    }
  }
);

// Suspender ou Reativar Empresa (governança auditável sem travar filas offline)
router.post(
  '/companies/:id/status',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const { id } = req.params;
      const { status, reason } = req.body;

    const isWarning = status === 'WARNING';
    const isSuspending = status === 'SUSPENDED';
    if (!status || !['ACTIVE', 'WARNING', 'SUSPENDED'].includes(status)) {
      return res.status(400).json({ error: 'Status deve ser "ACTIVE", "WARNING" ou "SUSPENDED".' });
    }

    if ((isSuspending || isWarning) && (!reason || typeof reason !== 'string' || reason.trim().length < 5)) {
      return res.status(400).json({ error: 'Justificativa é obrigatória (mínimo 5 caracteres).' });
    }

    const prisma = getPrisma();
    const company = await prisma.company.findUnique({ where: { id: id as string } });
    if (!company) {
      return res.status(404).json({ error: 'Empresa não encontrada.' });
    }

    const updated = await prisma.company.update({
      where: { id: id as string },
      data: {
        status: isSuspending ? 'SUSPENDED' : 'ACTIVE',
        commercialStatus: status,
        commercialStatusReason: status === 'ACTIVE' ? null : (reason ? reason.trim() : null),
        isActive: !isSuspending,
        suspensionReason: isSuspending ? reason.trim() : null,
        suspendedAt: isSuspending ? new Date() : null,
        suspendedByUserId: isSuspending ? req.user!.id : null,
      },
    });

      await logContractAudit({
        companyId: updated.id,
        action: isSuspending ? 'COMPANY_SUSPENDED' : 'COMPANY_REACTIVATED',
        authorUserId: req.user!.id,
        authorName: req.user!.name || 'Proprietário',
        details: { previousStatus: company.status, newStatus: status, reason: reason.trim() },
        reason: reason.trim(),
        req,
      });

      res.json({
        success: true,
        company: updated,
        message: isSuspending
          ? 'Empresa suspensa com sucesso. A recuperação de dados pendentes dos aparelhos permanece preservada.'
          : 'Empresa reativada com sucesso.',
      });
    } catch (error) {
      console.error('Erro ao alterar status da empresa:', error);
      res.status(500).json({ error: 'Erro interno ao alterar status da empresa.' });
    }
  }
);

// ── 4. Configuração da Taxa de Remuneração do Lumora com Vigência ─────────────

router.post(
  '/companies/:id/rates',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const { id } = req.params;
      const { ratePercentage, effectiveFrom, reason } = req.body;

      if (ratePercentage === undefined || ratePercentage === null) {
        return res.status(400).json({
          error: 'Percentual da remuneração do Lumora (ratePercentage) é obrigatório.',
        });
      }

      const parsedRate = Number(ratePercentage);
      if (isNaN(parsedRate) || parsedRate < 0 || parsedRate > 100) {
        return res.status(400).json({
          error: 'Percentual inválido. Deve ser um número entre 0.000% e 100.000%. Taxa 0% exige escolha explícita e significa gratuidade.',
        });
      }

      if (!reason || typeof reason !== 'string' || reason.trim().length < 5) {
        return res.status(400).json({
          error: 'Justificativa contratual da taxa é obrigatória (mínimo 5 caracteres).',
        });
      }

      if (!effectiveFrom) {
        return res.status(400).json({
          error: 'Data de início da vigência (effectiveFrom) é obrigatória.',
        });
      }

      const startDate = new Date(effectiveFrom);
      if (isNaN(startDate.getTime())) {
        return res.status(400).json({
          error: 'Data de início da vigência inválida.',
        });
      }

      const prisma = getPrisma();
      const company = await prisma.company.findUnique({ where: { id: id as string } });
      if (!company) {
        return res.status(404).json({ error: 'Empresa não encontrada.' });
      }

      // Buscar taxa atual em aberto da empresa
      const currentOpenRate = await prisma.companyPlatformRate.findFirst({
        where: {
          companyId: id as string,
          effectiveTo: null,
        },
        orderBy: { version: 'desc' },
      });

      // Validação de não-retroatividade sobre vigências passadas
      if (currentOpenRate) {
        if (startDate < new Date(currentOpenRate.effectiveFrom)) {
          return res.status(400).json({
            error: `A nova data de vigência (${startDate.toISOString()}) não pode ser anterior ao início da vigência atual (${new Date(currentOpenRate.effectiveFrom).toISOString()}).`,
          });
        }
      }

      // Calcular próxima versão contratual
      const maxVersionAgg = await prisma.companyPlatformRate.aggregate({
        where: { companyId: id as string },
        _max: { version: true },
      });
      const nextVersion = (maxVersionAgg._max.version || 0) + 1;

      // Executar transação: fecha vigência anterior no instante de início da nova e insere o novo registro
      const result = await prisma.$transaction(async (tx) => {
        if (currentOpenRate) {
          await tx.companyPlatformRate.update({
            where: { id: currentOpenRate.id },
            data: { effectiveTo: startDate },
          });
        }

        const newRate = await tx.companyPlatformRate.create({
          data: {
            companyId: id as string,
            version: nextVersion,
            ratePercentage: new Prisma.Decimal(parsedRate.toFixed(3)),
            effectiveFrom: startDate,
            effectiveTo: null,
            reason: reason.trim(),
            createdByUserId: req.user!.id,
            createdByName: req.user!.name || 'Proprietário',
          },
        });

        return newRate;
      });

      await logContractAudit({
        companyId: id as string,
        action: 'RATE_CONFIGURED',
        authorUserId: req.user!.id,
        authorName: req.user!.name || 'Proprietário',
        details: {
          version: result.version,
          ratePercentage: parsedRate,
          effectiveFrom: result.effectiveFrom,
          previousRateId: currentOpenRate ? currentOpenRate.id : null,
          reason: reason.trim(),
        },
        reason: reason.trim(),
        req,
      });

      res.status(201).json({
        success: true,
        rate: {
          id: result.id,
          version: result.version,
          ratePercentage: Number(result.ratePercentage),
          effectiveFrom: result.effectiveFrom,
          effectiveTo: result.effectiveTo,
          reason: result.reason,
          createdByName: result.createdByName,
          createdAt: result.createdAt,
        },
        message: `Taxa da plataforma Lumora (${parsedRate}%) configurada com sucesso para a empresa a partir de ${startDate.toLocaleDateString('pt-BR')}.`,
      });
    } catch (error) {
      console.error('Erro ao configurar taxa da empresa:', error);
      res.status(500).json({ error: 'Erro interno ao configurar taxa.' });
    }
  }
);

// ── 5. Consulta de Contrato Próprio pela Empresa (COMPANY_ADMIN) ─────────────

router.get('/my-company-contract', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userRole = req.user?.role;
    const companyId = req.user?.companyId;

    if (!userRole || !['SUPER_ADMIN', 'COMPANY_ADMIN', 'ADMIN'].includes(userRole)) {
      return res.status(403).json({ error: 'Acesso restrito a administradores da empresa.' });
    }

    if (!companyId) {
      return res.status(404).json({ error: 'Usuário não vinculado a uma empresa ativa.' });
    }

    const prisma = getPrisma();
    const company = await prisma.company.findUnique({
      where: { id: companyId },
      include: {
        platformRates: {
          orderBy: { version: 'desc' },
        },
      },
    });

    if (!company) {
      return res.status(404).json({ error: 'Empresa não encontrada.' });
    }

    const now = new Date();
    const currentRate =
      company.platformRates.find(
        (r) =>
          new Date(r.effectiveFrom) <= now &&
          (r.effectiveTo === null || new Date(r.effectiveTo) > now)
      ) || company.platformRates[0] || null;

    res.json({
      company: {
        id: company.id,
        name: company.name,
        legalName: company.legalName,
        tradeName: company.tradeName,
        cnpj: company.cnpj,
        status: company.status,
        isActive: company.isActive,
      },
      isRateConfigured: company.platformRates.length > 0,
      currentRate: currentRate
        ? {
            version: currentRate.version,
            ratePercentage: Number(currentRate.ratePercentage),
            effectiveFrom: currentRate.effectiveFrom,
            effectiveTo: currentRate.effectiveTo,
            reason: currentRate.reason,
          }
        : null,
      rateHistory: company.platformRates.map((r) => ({
        version: r.version,
        ratePercentage: Number(r.ratePercentage),
        effectiveFrom: r.effectiveFrom,
        effectiveTo: r.effectiveTo,
        reason: r.reason,
        createdAt: r.createdAt,
      })),
      notice: 'A remuneração do Lumora é definida pelo proprietário da plataforma conforme contrato e não pode ser alterada diretamente pela empresa.',
    });
  } catch (error) {
    console.error('Erro ao consultar contrato da própria empresa:', error);
    res.status(500).json({ error: 'Erro interno ao consultar contrato.' });
  }
});

// ── 6. Trilha de Auditoria Geral da Plataforma ───────────────────────────────

router.get(
  '/audit-logs',
  authenticateToken,
  requireCapability(['CONTRACT_MANAGEMENT', 'PLATFORM_FINANCE']),
  async (req: AuthRequest, res: Response) => {
    try {
      const prisma = getPrisma();
      const companyId = req.query.companyId as string | undefined;
      const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 200);
      const excludeTestExamples = req.query.excludeTestExamples === 'true';

      const where: Prisma.ContractAuditEventWhereInput = {};
      if (companyId) {
        where.companyId = companyId;
      }

      const logs = await prisma.contractAuditEvent.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        take: limit,
        include: {
          company: {
            select: { id: true, name: true, cnpj: true, classification: true },
          },
        },
      });

      const mappedLogs = logs.map((log) => {
        const isTestExample =
          isConfirmedTestCompany(log.companyId) ||
          (log.company as any)?.classification === 'TEST_DEMO';

        return {
          id: log.id,
          action: log.action,
          companyId: log.companyId,
          companyName: log.company?.name || 'Geral / Plataforma',
          authorUserId: log.authorUserId,
          authorName: log.authorName,
          details: JSON.parse(log.details || '{}'),
          reason: log.reason,
          ipAddress: log.ipAddress,
          createdAt: log.createdAt,
          isTestExample,
        };
      });

      const filteredLogs = excludeTestExamples
        ? mappedLogs.filter((l) => !l.isTestExample)
        : mappedLogs;

      res.json(filteredLogs);
    } catch (error) {
      console.error('Erro ao consultar logs de auditoria:', error);
      res.status(500).json({ error: 'Erro interno ao consultar logs de auditoria.' });
    }
  }
);

// ── Etapa 66: Gestão de Administradores da Empresa na Central do Proprietário ─

router.get(
  '/companies/:companyId/admins',
  authenticateToken,
  requireCapability(['CONTRACT_MANAGEMENT', 'PLATFORM_FINANCE']),
  async (req: AuthRequest, res: Response) => {
    try {
      const companyId = String(req.params.companyId || '').trim();
      const admins = await listCompanyAdmins(companyId);
      return res.json(admins);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({ error: error.message, ...(error.code ? { code: error.code } : {}) });
      }
      console.error('Erro ao listar administradores da empresa:', error);
      return res.status(500).json({ error: 'Erro interno ao listar administradores da empresa.' });
    }
  }
);

router.post(
  '/companies/:companyId/admins',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const companyId = String(req.params.companyId || '').trim();
      const created = await createCompanyAdmin(companyId, req.body, {
        userId: req.user!.id,
        userName: req.user!.name || 'Proprietário',
        ipAddress: req.ip || null,
      });
      return res.status(201).json(created);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({ error: error.message, ...(error.code ? { code: error.code } : {}) });
      }
      console.error('Erro ao criar administrador da empresa:', error);
      return res.status(500).json({ error: 'Erro interno ao cadastrar administrador da empresa.' });
    }
  }
);

router.put(
  '/companies/:companyId/admins/:userId',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const companyId = String(req.params.companyId || '').trim();
      const userId = String(req.params.userId || '').trim();
      const updated = await updateCompanyAdmin(companyId, userId, req.body, {
        userId: req.user!.id,
        userName: req.user!.name || 'Proprietário',
        ipAddress: req.ip || null,
      });
      return res.json(updated);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({ error: error.message, ...(error.code ? { code: error.code } : {}) });
      }
      console.error('Erro ao editar administrador da empresa:', error);
      return res.status(500).json({ error: 'Erro interno ao atualizar administrador da empresa.' });
    }
  }
);

router.delete(
  '/companies/:companyId/admins/:userId',
  authenticateToken,
  requireCapability('CONTRACT_MANAGEMENT'),
  requireStepUpAuth,
  async (req: AuthRequest, res: Response) => {
    try {
      const companyId = String(req.params.companyId || '').trim();
      const userId = String(req.params.userId || '').trim();
      const result = await deleteCompanyAdmin(companyId, userId, {
        userId: req.user!.id,
        userName: req.user!.name || 'Proprietário',
        ipAddress: req.ip || null,
      });
      return res.json(result);
    } catch (error: any) {
      if (error?.status) {
        return res.status(error.status).json({ error: error.message, ...(error.code ? { code: error.code } : {}) });
      }
      console.error('Erro ao excluir administrador da empresa:', error);
      return res.status(500).json({ error: 'Erro interno ao remover administrador da empresa.' });
    }
  }
);

export default router;
