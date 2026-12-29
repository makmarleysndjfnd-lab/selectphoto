import { prisma } from './prisma';
import {
  PROJECT_COMPANY_ID,
  isConfirmedTestCompany,
} from '../constants/companyClassification';
import { recordOperationalAuditEvent } from './operationalAuditService';

export interface CompanyCleanupCandidate {
  id: string;
  name: string;
  tradeName: string | null;
  cnpj: string | null;
  classification: string;
  commercialStatus: string;
  createdAt: Date;
  counts: {
    users: number;
    clients: number;
    sales: number;
    creditAgreements: number;
  };
}

export interface TestDemoCleanupPreviewResult {
  readyToPurge: CompanyCleanupCandidate[];
  legacyOperationalCandidates: CompanyCleanupCandidate[];
  summary: {
    readyCount: number;
    legacyCandidateCount: number;
  };
}

const LEGACY_TEST_NAME_PATTERNS: RegExp[] = [
  /\b(teste|test|demo|homolog|homologa|homologacao|sandbox|fictici|simula|simulacao|mock)\b/i,
  /\betapa\s*\d+\b/i,
  /^empresa\s+[ab]\b/i,
];

export function looksLikeLegacyTestCompany(company: {
  id: string;
  name?: string | null;
  tradeName?: string | null;
  legalName?: string | null;
  classification?: string | null;
}): boolean {
  if (!company?.id || company.id === PROJECT_COMPANY_ID) return false;
  if (isConfirmedTestCompany(company.id)) return true;
  if (company.classification === 'TEST_DEMO') return false;

  const haystack = [company.name, company.tradeName, company.legalName]
    .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
    .join(' ');
  if (!haystack) return false;
  return LEGACY_TEST_NAME_PATTERNS.some((rx) => rx.test(haystack));
}

export async function getTestDemoCleanupPreview(): Promise<TestDemoCleanupPreviewResult> {
  const companies = await prisma.company.findMany({
    where: {
      id: { not: PROJECT_COMPANY_ID },
    },
    include: {
      _count: {
        select: {
          users: true,
          clients: true,
          sales: true,
          creditAgreements: true,
        },
      },
    },
    orderBy: [{ createdAt: 'desc' }, { name: 'asc' }],
  });

  const readyToPurge: CompanyCleanupCandidate[] = [];
  const legacyOperationalCandidates: CompanyCleanupCandidate[] = [];

  for (const c of companies) {
    if (c.id === PROJECT_COMPANY_ID) continue;
    const item: CompanyCleanupCandidate = {
      id: c.id,
      name: c.name,
      tradeName: c.tradeName || null,
      cnpj: c.cnpj || null,
      classification: (c as any).classification || 'OPERATIONAL',
      commercialStatus: c.commercialStatus || c.status || 'ACTIVE',
      createdAt: c.createdAt,
      counts: {
        users: c._count.users,
        clients: c._count.clients,
        sales: c._count.sales,
        creditAgreements: c._count.creditAgreements,
      },
    };

    if (item.classification === 'TEST_DEMO') {
      readyToPurge.push(item);
    } else if (looksLikeLegacyTestCompany(c)) {
      legacyOperationalCandidates.push(item);
    }
  }

  return {
    readyToPurge,
    legacyOperationalCandidates,
    summary: {
      readyCount: readyToPurge.length,
      legacyCandidateCount: legacyOperationalCandidates.length,
    },
  };
}

export interface CompanyPurgeResult {
  success: true;
  purgedCompany: {
    id: string;
    name: string;
    classification: string;
    counts: {
      users: number;
      clients: number;
      sales: number;
      creditAgreements: number;
    };
  };
}

export async function purgeTestDemoCompany(params: {
  companyId: string;
  actorUserId: string;
  actorName: string;
  ipAddress?: string | null;
}): Promise<CompanyPurgeResult> {
  return executeCompanyPurgeInternal({
    ...params,
    requireTestDemoClassification: true,
    auditAction: 'TEST_DEMO_COMPANY_PURGED',
    auditReason: 'Exclusão definitiva de empresa classificada como TEST_DEMO pelo SuperAdmin',
  });
}

export async function deleteCompanyAsSuperAdmin(params: {
  companyId: string;
  actorUserId: string;
  actorCompanyId?: string | null;
  actorName: string;
  ipAddress?: string | null;
}): Promise<
  CompanyPurgeResult & {
    message: string;
    deletedCompany: CompanyPurgeResult['purgedCompany'];
  }
> {
  const result = await executeCompanyPurgeInternal({
    ...params,
    requireTestDemoClassification: false,
    auditAction: 'SUPERADMIN_COMPANY_DELETED',
    auditReason: 'Exclusão definitiva de empresa realizada pelo SuperAdmin',
  });
  return {
    ...result,
    message: 'Empresa excluída com sucesso.',
    deletedCompany: result.purgedCompany,
  };
}

async function executeCompanyPurgeInternal(params: {
  companyId: string;
  actorUserId: string;
  actorCompanyId?: string | null;
  actorName: string;
  ipAddress?: string | null;
  requireTestDemoClassification: boolean;
  auditAction: string;
  auditReason: string;
}): Promise<CompanyPurgeResult> {
  const companyId = String(params.companyId || '').trim();
  if (!companyId) {
    throw { status: 400, error: 'COMPANY_ID_REQUIRED', message: 'ID da empresa é obrigatório.' };
  }

  // Proteção da empresa principal operacional aplicada somente em purges automáticos/em lote TEST_DEMO.
  // Na exclusão individual deliberada pelo SuperAdmin, o SuperAdmin é 100% independente de qualquer empresa
  // e é desvinculado (companyId: null, teamId: null) dentro da transação sem nunca ser apagado.
  if (params.requireTestDemoClassification && companyId === PROJECT_COMPANY_ID) {
    throw {
      status: 403,
      error: 'PROTECTED_PROJECT_COMPANY',
      message: 'A empresa operacional principal do projeto é protegida na limpeza de testes/demo.',
    };
  }

  const company = await prisma.company.findUnique({
    where: { id: companyId },
    include: {
      _count: {
        select: {
          users: true,
          clients: true,
          sales: true,
          creditAgreements: true,
        },
      },
    },
  });

  if (!company) {
    throw { status: 404, error: 'COMPANY_NOT_FOUND', message: 'Empresa não encontrada.' };
  }

  const currentClassification = (company as any).classification || 'OPERATIONAL';
  if (params.requireTestDemoClassification && currentClassification !== 'TEST_DEMO') {
    throw {
      status: 400,
      error: 'ONLY_TEST_DEMO_PURGE_ALLOWED',
      message:
        'Apenas empresas classificadas como TEST_DEMO podem ser excluídas definitivamente. Altere a classificação para TEST_DEMO antes se ela for realmente uma empresa de teste.',
    };
  }

  const countsSnapshot = {
    users: company._count.users,
    clients: company._count.clients,
    sales: company._count.sales,
    creditAgreements: company._count.creditAgreements,
  };

  await prisma.$transaction(
    async (tx) => {
      const companyUsers = await tx.user.findMany({
        where: { companyId },
        select: { id: true, role: true },
      });

      const superAdminIds = companyUsers
        .filter((u) => u.id === params.actorUserId || u.role === 'SUPER_ADMIN')
        .map((u) => u.id);
      const userIdsToDelete = companyUsers
        .filter((u) => u.id !== params.actorUserId && u.role !== 'SUPER_ADMIN')
        .map((u) => u.id);

      if (superAdminIds.length > 0) {
        await tx.user.updateMany({
          where: { id: { in: superAdminIds }, companyId },
          data: { companyId: null, teamId: null },
        });
      }

      // Desvincula referências com onDelete: SetNull / auditoria antes da remoção
      await tx.operationalAuditEvent.updateMany({
        where: { companyId },
        data: { companyId: null },
      });
      if (userIdsToDelete.length > 0) {
        await tx.operationalAuditEvent.updateMany({
          where: { authorUserId: { in: userIdsToDelete } },
          data: { authorUserId: null },
        });
        await tx.operationalReviewAlert.updateMany({
          where: { reviewedByUserId: { in: userIdsToDelete } },
          data: { reviewedByUserId: null },
        });
        await tx.supportTicket.updateMany({
          where: { assignedToUserId: { in: userIdsToDelete } },
          data: { assignedToUserId: null },
        });
        await tx.supportAccessGrant.updateMany({
          where: { approvedByUserId: { in: userIdsToDelete } },
          data: { approvedByUserId: null },
        });
        await tx.supportAccessGrant.updateMany({
          where: { revokedByUserId: { in: userIdsToDelete } },
          data: { revokedByUserId: null },
        });
        await tx.staffAdvanceEntry.updateMany({
          where: { createdById: { in: userIdsToDelete } },
          data: { createdById: null },
        });
        await tx.accountDeletionRequest.updateMany({
          where: { processedByUserId: { in: userIdsToDelete } },
          data: { processedByUserId: null },
        });
      }

      // 1. Ajustes de venda (createdBy tem onDelete: Restrict em User)
      await tx.saleAdjustment.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ createdById: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.buyerPurchaseConfirmation.deleteMany({ where: { companyId } });
      await tx.batchCommissionAdjustment.deleteMany({ where: { companyId } });
      await tx.staffAdvanceEntry.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ userId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });

      // 2. Demonstrativos da plataforma e custos (podem referenciar User sem Cascade)
      await tx.platformStatementAdjustment.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ createdByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.platformStatementPayment.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ recordedByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.platformStatementItem.deleteMany({ where: { companyId } });
      await tx.platformMonthlyStatement.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ closedByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.platformCostEntry.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ createdByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.operationalReviewAlert.deleteMany({ where: { companyId } });
      await tx.contractAuditEvent.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ authorUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.companyPlatformRate.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ createdByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });

      // 3. Suporte e alertas internos
      await tx.supportTicketAttachment.deleteMany({
        where: { ticket: { companyId } },
      });
      await tx.supportAccessGrant.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ requestedByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.supportTicketMessage.deleteMany({
        where: {
          OR: [
            { ticket: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ authorUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.supportTicket.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ creatorUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.internalOperationalAlert.deleteMany({ where: { companyId } });

      // 4. Integrações, consumo de API e tarifas
      await tx.integrationAuditEvent.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ authorUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.apiQuotaAlert.deleteMany({ where: { companyId } });
      await tx.apiUsageLog.deleteMany({ where: { companyId } });
      await tx.apiUsageRecord.deleteMany({ where: { companyId } });
      await tx.companyApiTariff.deleteMany({ where: { companyId } });
      await tx.companyIntegration.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ createdByUserId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });

      // 5. Crediário, Asaas, Negativação e Fechamentos Mensais
      await tx.creditPaymentAllocation.deleteMany({
        where: {
          OR: [
            { payment: { companyId } },
            { installment: { agreement: { companyId } } },
          ],
        },
      });
      await tx.creditNegativationRecord.deleteMany({ where: { companyId } });
      await tx.creditCommissionAdjustment.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.creditCommission.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.creditAgreementRenegotiation.deleteMany({
        where: {
          OR: [
            { agreement: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ authorId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.creditInstallment.deleteMany({
        where: { agreement: { companyId } },
      });
      await tx.creditPayment.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [
                  { receiverUserId: { in: userIdsToDelete } },
                  { reversedByUserId: { in: userIdsToDelete } },
                ]
              : []),
          ],
        },
      });
      await tx.asaasDuplicatePaymentAlert.deleteMany({ where: { companyId } });
      await tx.asaasCharge.deleteMany({ where: { companyId } });
      await tx.asaasWebhookEvent.deleteMany({ where: { companyId } });
      await tx.asaasSyncQueue.deleteMany({ where: { companyId } });
      await tx.monthlyCreditClosingPayout.deleteMany({
        where: {
          OR: [
            { closing: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ authorId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.monthlyCreditClosing.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [
                  { sellerId: { in: userIdsToDelete } },
                  { closedByUserId: { in: userIdsToDelete } },
                ]
              : []),
          ],
        },
      });
      await tx.creditAgreement.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.asaasConfig.deleteMany({ where: { companyId } });

      // 6. Vendas, Não-Vendas e Fichas (Clients)
      await tx.salePayment.deleteMany({ where: { sale: { companyId } } });
      await tx.nonSale.deleteMany({
        where: {
          OR: [
            { companyId },
            { client: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.sale.deleteMany({
        where: {
          OR: [
            { companyId },
            { client: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.sellerPhoto.deleteMany({
        where: {
          OR: [
            { companyId },
            { client: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.evaluation.deleteMany({ where: { client: { companyId } } });
      await tx.appointment.deleteMany({
        where: {
          OR: [
            { client: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ responsibleId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.child.deleteMany({ where: { client: { companyId } } });
      await tx.clientTimeline.deleteMany({ where: { client: { companyId } } });
      await tx.clientEditRequest.deleteMany({
        where: {
          OR: [
            { companyId },
            { client: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ photographerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.bookTransfer.deleteMany({ where: { companyId } });
      await tx.client.deleteMany({ where: { companyId } });

      // 7. Lotes, Capas, Frota, Custos e Fechamentos Diários
      await tx.bookBatch.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ photographerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.sellerCityClosing.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ sellerId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      if (userIdsToDelete.length > 0) {
        await tx.dailyClosing.deleteMany({
          where: { sellerId: { in: userIdsToDelete } },
        });
        await tx.personalAppointment.deleteMany({
          where: { sellerId: { in: userIdsToDelete } },
        });
        await tx.sellerCoverBalance.deleteMany({
          where: { sellerId: { in: userIdsToDelete } },
        });
      }
      await tx.sellerCoverTransfer.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [
                  { sellerId: { in: userIdsToDelete } },
                  { adminId: { in: userIdsToDelete } },
                ]
              : []),
          ],
        },
      });
      await tx.coverStockBatch.deleteMany({ where: { companyId } });
      await tx.cost.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ userId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.carChecklist.deleteMany({
        where: {
          OR: [
            { car: { companyId } },
            ...(userIdsToDelete.length > 0
              ? [{ driverId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      await tx.car.deleteMany({ where: { companyId } });
      await tx.commercialEvent.deleteMany({ where: { companyId } });
      await tx.tripSettings.deleteMany({ where: { companyId } });
      await tx.notification.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [
                  { senderId: { in: userIdsToDelete } },
                  { recipientId: { in: userIdsToDelete } },
                ]
              : []),
          ],
        },
      });

      // 8. Telemetria, Novos Módulos Etapa 69, Configurações, Equipes, Usuários e Empresa
      await tx.storedFinancialPdf.deleteMany({ where: { companyId } });
      await tx.monthlyClosingAdjustment.deleteMany({ where: { companyId } });
      await tx.monthlyStaffClosing.deleteMany({ where: { companyId } });
      await tx.dailyCashRepasseProof.deleteMany({ where: { companyId } });
      await tx.salePriceOverrideRequest.deleteMany({ where: { companyId } });
      await tx.deviceTelemetry.deleteMany({ where: { companyId } });
      await tx.companyEventSearchConfig.deleteMany({ where: { companyId } });
      await tx.companyOperationalConfig.deleteMany({ where: { companyId } });
      await tx.stateRadarCache.deleteMany({
        where: { state: { contains: `:${companyId}:` } },
      });
      await tx.accountDeletionRequest.deleteMany({
        where: {
          OR: [
            { companyId },
            ...(userIdsToDelete.length > 0
              ? [{ userId: { in: userIdsToDelete } }]
              : []),
          ],
        },
      });
      if (userIdsToDelete.length > 0) {
        await tx.stepUpSession.deleteMany({
          where: { userId: { in: userIdsToDelete } },
        });
        await tx.ownerCapability.deleteMany({
          where: { userId: { in: userIdsToDelete } },
        });
        await tx.userRecoveryChallenge.deleteMany({
          where: { userId: { in: userIdsToDelete } },
        });
        await tx.userRecoveryEmail.deleteMany({
          where: { userId: { in: userIdsToDelete } },
        });
        await tx.car.updateMany({
          where: { currentUserId: { in: userIdsToDelete } },
          data: { currentUserId: null },
        });
        await tx.user.updateMany({
          where: { id: { in: userIdsToDelete } },
          data: { teamId: null },
        });
        await tx.user.deleteMany({
          where: { id: { in: userIdsToDelete } },
        });
      }
      await tx.team.deleteMany({ where: { companyId } });
      await tx.company.delete({ where: { id: companyId } });
    },
    { timeout: 60000 }
  );

  await recordOperationalAuditEvent({
    companyId: null,
    category: 'GOVERNANCE',
    action: params.auditAction,
    entityType: 'COMPANY',
    entityReference: company.name,
    entityId: company.id,
    previousValues: {
      id: company.id,
      name: company.name,
      tradeName: company.tradeName || null,
      cnpj: company.cnpj || null,
      classification: currentClassification,
      counts: countsSnapshot,
    },
    newValues: { purged: true, purgedAt: new Date().toISOString() },
    reason: params.auditReason,
    authorUserId: params.actorUserId,
    authorName: params.actorName,
    authorRole: 'SUPER_ADMIN',
    ipAddress: params.ipAddress || null,
  });

  return {
    success: true,
    purgedCompany: {
      id: company.id,
      name: company.name,
      classification: currentClassification,
      counts: countsSnapshot,
    },
  };
}

export async function purgeTestDemoCompaniesBatch(params: {
  companyIds: string[];
  actorUserId: string;
  actorName: string;
  ipAddress?: string | null;
}): Promise<{
  success: true;
  purgedCount: number;
  purgedCompanies: Array<{
    id: string;
    name: string;
    counts: {
      users: number;
      clients: number;
      sales: number;
      creditAgreements: number;
    };
  }>;
}> {
  const uniqueIds = Array.from(
    new Set(
      (Array.isArray(params.companyIds) ? params.companyIds : [])
        .map((id) => String(id || '').trim())
        .filter(Boolean)
    )
  );

  if (uniqueIds.length === 0) {
    throw {
      status: 400,
      error: 'COMPANY_IDS_REQUIRED',
      message: 'Selecione ao menos uma empresa TEST_DEMO para excluir.',
    };
  }

  if (uniqueIds.includes(PROJECT_COMPANY_ID)) {
    throw {
      status: 403,
      error: 'PROTECTED_PROJECT_COMPANY',
      message: 'A empresa principal operacional do projeto não pode participar da exclusão em lote.',
    };
  }

  // Pré-validação em lote antes de iniciar qualquer exclusão
  const targets = await prisma.company.findMany({
    where: { id: { in: uniqueIds } },
    select: { id: true, name: true, classification: true },
  });

  if (targets.length !== uniqueIds.length) {
    const foundSet = new Set(targets.map((t) => t.id));
    const missing = uniqueIds.filter((id) => !foundSet.has(id));
    throw {
      status: 404,
      error: 'COMPANY_NOT_FOUND',
      message: `Empresa(s) não encontrada(s): ${missing.join(', ')}`,
    };
  }

  const nonTestTargets = targets.filter((t) => (t as any).classification !== 'TEST_DEMO');
  if (nonTestTargets.length > 0) {
    throw {
      status: 400,
      error: 'ONLY_TEST_DEMO_PURGE_ALLOWED',
      message: `Exclusão bloqueada para empresas operacionais: ${nonTestTargets
        .map((t) => t.name)
        .join(', ')}. Reclassifique manualmente para TEST_DEMO apenas se forem realmente de teste.`,
    };
  }

  const purgedCompanies: Array<{
    id: string;
    name: string;
    counts: {
      users: number;
      clients: number;
      sales: number;
      creditAgreements: number;
    };
  }> = [];

  for (const id of uniqueIds) {
    const res = await purgeTestDemoCompany({
      companyId: id,
      actorUserId: params.actorUserId,
      actorName: params.actorName,
      ipAddress: params.ipAddress,
    });
    purgedCompanies.push({
      id: res.purgedCompany.id,
      name: res.purgedCompany.name,
      counts: res.purgedCompany.counts,
    });
  }

  return {
    success: true,
    purgedCount: purgedCompanies.length,
    purgedCompanies,
  };
}
