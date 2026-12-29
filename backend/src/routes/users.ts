import { Router, Request, Response } from 'express';
import { prisma } from '../services/prisma';
import bcrypt from 'bcrypt';
import crypto from 'crypto';
import { authenticateToken, requireAdmin, AuthRequest, VALID_ROLES, ROLE_RANK } from '../middleware/authMiddleware';
import { requireCompanyFeature } from '../middleware/companyFeatureMiddleware';
import { upload, safeUpload, getUploadedFileUrl } from '../middleware/upload';
import { recordOperationalAuditEvent } from '../services/operationalAuditService';
import {
  normalizeSellerBookProfile,
  normalizeSellerVehicleType,
} from '../utils/commission';

const router = Router();

function parseUserSellerCommissionProfile(
  body: any,
  fallback?: {
    usesOwnCar?: boolean;
    sellerVehicleType?: string | null;
    sellerBookProfile?: string | null;
    salesType?: string | null;
  }
) {
  const rawVehicle = body?.sellerVehicleType;
  const rawUsesOwn = body?.usesOwnCar;
  let isOwnCar = fallback?.usesOwnCar === true;

  if (rawVehicle !== undefined && rawVehicle !== null && String(rawVehicle).trim() !== '') {
    const upper = String(rawVehicle).trim().toUpperCase();
    if (!['COMPANY_CAR', 'OWN_CAR'].includes(upper)) {
      throw Object.assign(
        new Error('sellerVehicleType inválido. Use COMPANY_CAR ou OWN_CAR.'),
        { status: 400 }
      );
    }
    isOwnCar = upper === 'OWN_CAR';
  } else if (rawUsesOwn !== undefined && rawUsesOwn !== null && String(rawUsesOwn).trim() !== '') {
    isOwnCar = rawUsesOwn === 'true' || rawUsesOwn === true;
  } else if (fallback) {
    isOwnCar = normalizeSellerVehicleType(fallback.sellerVehicleType, fallback.usesOwnCar) === 'OWN_CAR';
  }

  const sellerVehicleType = isOwnCar ? 'OWN_CAR' : 'COMPANY_CAR';

  const rawProfile = body?.sellerBookProfile;
  const rawSalesType = body?.salesType;
  let sellerBookProfile = fallback
    ? normalizeSellerBookProfile(fallback.sellerBookProfile, fallback.salesType)
    : 'VIRGIN';

  if (rawProfile !== undefined && rawProfile !== null && String(rawProfile).trim() !== '') {
    const upperP = String(rawProfile).trim().toUpperCase();
    if (!['VIRGIN', 'REBOLO', 'BOTH'].includes(upperP)) {
      throw Object.assign(
        new Error('sellerBookProfile inválido. Use VIRGIN, REBOLO ou BOTH.'),
        { status: 400 }
      );
    }
    sellerBookProfile = upperP as 'VIRGIN' | 'REBOLO' | 'BOTH';
  } else if (rawSalesType !== undefined && rawSalesType !== null && String(rawSalesType).trim() !== '') {
    sellerBookProfile = normalizeSellerBookProfile(null, String(rawSalesType));
  }

  const salesType =
    rawSalesType !== undefined && rawSalesType !== null && String(rawSalesType).trim() !== ''
      ? String(rawSalesType).trim()
      : sellerBookProfile === 'REBOLO'
        ? 'REBOLO'
        : sellerBookProfile === 'BOTH'
          ? 'BOTH'
          : 'BOOK';

  return { usesOwnCar: isOwnCar, sellerVehicleType, sellerBookProfile, salesType };
}


// ── ROTAS ESTÁTICAS E DE PERFIL (DEVEM FICAR ANTES DE /:id) ───────────────────

// Update own profile name
router.put('/profile', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    const { name } = req.body;
    if (!userId || !name || typeof name !== 'string' || name.trim().length === 0) {
      return res.status(400).json({ error: 'Name is required' });
    }
    const updatedUser = await prisma.user.update({
      where: { id: userId },
      data: { name: name.trim() },
      select: { id: true, name: true, email: true, role: true }
    });
    res.json(updatedUser);
  } catch (error) {
    console.error('Error updating user profile:', error);
    res.status(500).json({ error: 'Failed to update profile' });
  }
});

const PIX_MANAGER_ROLES = ['SUPER_ADMIN', 'COMPANY_ADMIN', 'ADMIN', 'SUPERVISOR', 'SELLER_MANAGER'];

router.get('/me/pix-key', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    if (!req.user?.id) return res.status(401).json({ error: 'Unauthorized' });
    if (!PIX_MANAGER_ROLES.includes(req.user.role || '')) {
      return res.status(403).json({ error: 'Sem permissão para gerenciar a chave PIX de repasse' });
    }
    const user = await prisma.user.findUnique({
      where: { id: req.user.id },
      select: { pixKey: true },
    });
    return res.json({ pixKey: user?.pixKey || '' });
  } catch (_) {
    return res.status(500).json({ error: 'Falha ao carregar chave PIX' });
  }
});

router.put('/me/pix-key', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    if (!req.user?.id) return res.status(401).json({ error: 'Unauthorized' });
    if (!PIX_MANAGER_ROLES.includes(req.user.role || '')) {
      return res.status(403).json({ error: 'Sem permissão para gerenciar a chave PIX de repasse' });
    }
    const pixKey = typeof req.body?.pixKey === 'string' ? req.body.pixKey.trim() : '';
    if (pixKey.length > 140) {
      return res.status(400).json({ error: 'Chave PIX excede o tamanho permitido' });
    }
    const user = await prisma.user.update({
      where: { id: req.user.id },
      data: { pixKey: pixKey || null },
      select: { pixKey: true },
    });
    return res.json({ pixKey: user.pixKey || '' });
  } catch (_) {
    return res.status(500).json({ error: 'Falha ao salvar chave PIX' });
  }
});

// Get all users in the same company (accessible by any logged in user)
router.get('/company', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    if (!req.user?.companyId && req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Empresa não identificada' });
    }

    const users = await prisma.user.findMany({
      where: { companyId: req.user?.companyId, role: { not: 'SUPER_ADMIN' } },
      select: {
        id: true,
        name: true,
        role: true,
        email: true,
        active: true,
        usesOwnCar: true,
        sellerVehicleType: true,
        sellerBookProfile: true,
        salesType: true,
        sellerBlocked: true,
        sellerBlockedReason: true,
      },
      orderBy: { name: 'asc' }
    });
    res.json(users);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch company users' });
  }
});

// Update FCM Token
router.put('/me/fcm-token', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const { token } = req.body;
    if (!token) return res.status(400).json({ error: 'Token is required' });

    if (!req.user?.id) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    await prisma.user.update({
      where: { id: req.user.id },
      data: { fcmToken: token }
    });

    res.json({ message: 'FCM Token updated' });
  } catch (error) {
    console.error('Error updating fcm token:', error);
    res.status(500).json({ error: 'Failed to update fcm token' });
  }
});

// Solicitação Persistente de Inativação / Exclusão de Conta (Apple Guideline 5.1.1(v) & Google Play User Data)
router.post('/me/request-deletion', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    if (!userId) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    const { confirmation, reason, acknowledgeUnsyncedData } = req.body;
    if (confirmation !== 'DELETE_MY_ACCOUNT') {
      return res.status(400).json({
        error: 'Confirmation string "DELETE_MY_ACCOUNT" required',
        message: 'Para registrar a solicitação de inativação e exclusão, envie confirmation: "DELETE_MY_ACCOUNT".',
      });
    }

    // 1. Verificação de idempotência: se já existir pedido ativo em PENDING_REVIEW, retornar existente sem duplicar
    const existingRequest = await prisma.accountDeletionRequest.findFirst({
      where: {
        userId,
        status: 'PENDING_REVIEW',
      },
    });

    if (existingRequest) {
      return res.status(200).json({
        success: true,
        alreadyRequested: true,
        message: 'Já existe uma solicitação de exclusão em andamento para esta conta.',
        request: {
          id: existingRequest.id,
          status: existingRequest.status,
          requestedAt: existingRequest.createdAt,
          scheduledAnonymizeAt: existingRequest.scheduledAnonymizeAt,
        },
        notice: 'A conta permanece inativada aguardando o processamento do prazo de carência e auditoria contábil.',
      });
    }

    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, name: true, cpf: true, role: true, companyId: true },
    });

    if (!user) {
      return res.status(404).json({ error: 'User not found' });
    }

    const scheduledDate = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000); // 30 dias para auditoria contábil/trabalhista

    // 2. Criar registro persistente do pedido com metadata de auditoria
    const deletionRequest = await prisma.accountDeletionRequest.create({
      data: {
        userId,
        companyId: user.companyId,
        status: 'PENDING_REVIEW',
        reason: typeof reason === 'string' && reason.trim().length > 0 ? reason.trim().substring(0, 500) : 'Solicitação iniciada pelo operador',
        scheduledAnonymizeAt: scheduledDate,
        metadata: JSON.stringify({
          clientIp: req.ip || req.socket.remoteAddress,
          userAgent: req.headers['user-agent'] || 'unknown',
          role: user.role,
          acknowledgeUnsyncedData: !!acknowledgeUnsyncedData,
        }),
      },
    });

    // 3. Inativar acesso ao app e revogar push tokens (sem apagar senha nem dados relacionais prematuramente)
    await prisma.user.update({
      where: { id: userId },
      data: {
        active: false,
        fcmToken: null,
      },
    });

    // 4. Notificar administradores da empresa sobre a solicitação
    if (user.companyId) {
      const admins = await prisma.user.findMany({
        where: {
          companyId: user.companyId,
          role: { in: ['ADMIN', 'COMPANY_ADMIN', 'SUPER_ADMIN'] },
          active: true,
        },
        select: { id: true },
      });

      for (const admin of admins) {
        await prisma.notification.create({
          data: {
            companyId: user.companyId,
            recipientId: admin.id,
            title: 'Solicitação de Exclusão de Conta',
            message: `O operador ${user.name} (CPF: ${user.cpf || 'N/A'}) solicitou a exclusão de sua conta. Protocolo: ${deletionRequest.id}.`,
            type: 'SYSTEM',
            status: 'UNREAD',
          },
        }).catch(() => {});
      }
    }

    res.json({
      success: true,
      message: 'Sua conta foi inativada imediatamente e o pedido formal de exclusão foi registrado com protocolo rastreável.',
      request: {
        id: deletionRequest.id,
        status: deletionRequest.status,
        requestedAt: deletionRequest.createdAt,
        scheduledAnonymizeAt: deletionRequest.scheduledAnonymizeAt,
      },
      retentionNotice: {
        summary: 'Dados pessoais serão tratados conforme as normas legais aplicáveis:',
        accessLogs: {
          period: '6 meses',
          legalBasis: 'Art. 15 da Lei nº 12.965/2014 (Marco Civil da Internet) — guarda sob sigilo de registros de acesso a aplicações.',
        },
        taxAndCommercialRecords: {
          period: '5 anos',
          legalBasis: 'Arts. 173/174 do Código Tributário Nacional, Art. 206 § 5º do Código Civil e Art. 27 do Código de Defesa do Consumidor — contratos, vendas, fichas e comissões pertencentes à empresa controladora.',
        },
        localQueueNotice: 'Rascunhos ou fotos pendentes no dispositivo não sincronizados antes da inativação devem ser sincronizados ou exportados pelo suporte antes da desinstalação.',
      },
    });
  } catch (error) {
    console.error('Error processing account deletion request:', error);
    res.status(500).json({ error: 'Falha ao processar solicitação de exclusão' });
  }
});

// Autoexclusão imediata e segura da conta com confirmação explícita de senha atual,
// revogação imediata de sessão (activeSessionId: null / passwordResetAt) e anonimização de credenciais,
// preservando registros financeiros e fiscais obrigatórios da empresa.
router.post('/me/delete-account', authenticateToken, async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.id;
    if (!userId) {
      return res.status(401).json({ error: 'Sessão inválida' });
    }

    const currentPassword =
      typeof req.body?.currentPassword === 'string' ? req.body.currentPassword : '';
    if (!currentPassword.trim()) {
      return res.status(400).json({ error: 'Confirme sua senha atual para excluir a conta.' });
    }

    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        name: true,
        cpf: true,
        email: true,
        role: true,
        companyId: true,
        password: true,
        active: true,
      },
    });

    if (!user || !user.active) {
      return res.status(403).json({ error: 'Conta já inativa ou não encontrada.' });
    }

    const passwordMatches = await bcrypt.compare(currentPassword, user.password);
    if (!passwordMatches) {
      return res.status(401).json({ error: 'Senha atual incorreta.' });
    }

    const now = new Date();
    const shortId = user.id.slice(0, 8);
    const anonSlug = `${shortId}_${Date.now().toString(36)}`;
    const reason =
      typeof req.body?.reason === 'string' && req.body.reason.trim().length > 0
        ? req.body.reason.trim().slice(0, 500)
        : 'Exclusão de conta confirmada pelo próprio usuário';

    await prisma.$transaction(async (tx) => {
      await tx.user.update({
        where: { id: user.id },
        data: {
          name: `Usuário Excluído (${shortId})`,
          cpf: user.cpf ? `anon_${anonSlug}` : null,
          email: null,
          phone: null,
          emergencyPhone: null,
          address: null,
          rg: null,
          criminalRecordUrl: null,
          profilePhotoUrl: null,
          password: `$2b$10$DELETED_${crypto.randomBytes(16).toString('hex')}`,
          active: false,
          activeSessionId: null,
          activeDeviceId: null,
          sessionStartedAt: null,
          passwordResetAt: now,
          fcmToken: null,
          pixKey: null,
        },
      });

      await tx.userRecoveryEmail.deleteMany({ where: { userId: user.id } });
      await tx.userRecoveryChallenge.deleteMany({ where: { userId: user.id } });

      const pendingRequests = await tx.accountDeletionRequest.findMany({
        where: { userId: user.id, status: 'PENDING_REVIEW' },
        select: { id: true },
      });

      if (pendingRequests.length > 0) {
        await tx.accountDeletionRequest.updateMany({
          where: { id: { in: pendingRequests.map((r) => r.id) } },
          data: {
            status: 'APPROVED_ANONYMIZED',
            processedAt: now,
            processedByUserId: user.id,
          },
        });
      } else {
        await tx.accountDeletionRequest.create({
          data: {
            userId: user.id,
            companyId: user.companyId,
            status: 'APPROVED_ANONYMIZED',
            reason,
            scheduledAnonymizeAt: now,
            processedAt: now,
            processedByUserId: user.id,
            metadata: JSON.stringify({
              selfService: true,
              role: user.role,
              ip: req.ip || null,
            }),
          },
        });
      }

      await recordOperationalAuditEvent(
        {
          companyId: user.companyId,
          category: 'CONDITIONS',
          action: 'USER_ACCOUNT_DELETED_SELF',
          entityType: 'User',
          entityId: user.id,
          entityReference: shortId,
          previousValues: { role: user.role, active: true },
          newValues: { active: false, anonymized: true, sessionRevoked: true },
          reason,
          authorUserId: user.id,
          authorName: shortId,
          authorRole: user.role,
        },
        tx
      );
    });

    return res.json({
      deleted: true,
      deactivated: true,
      anonymized: true,
      sessionRevoked: true,
      preservedFiscalAndFinancialRecords: true,
      message: 'Conta excluída e sessão encerrada com segurança.',
    });
  } catch (error) {
    console.error('Error during self-service account deletion:', error);
    return res.status(500).json({ error: 'Falha ao processar exclusão segura da conta' });
  }
});

// Listar solicitações de exclusão de conta (Admin only)
router.get('/deletion-requests', authenticateToken, requireAdmin, async (req: AuthRequest, res: Response) => {
  try {
    const companyId = req.user?.companyId;
    const isSuperAdmin = req.user?.role === 'SUPER_ADMIN';

    const requests = await prisma.accountDeletionRequest.findMany({
      where: isSuperAdmin ? {} : { companyId },
      include: {
        user: {
          select: { id: true, name: true, cpf: true, role: true, active: true },
        },
        processedBy: {
          select: { id: true, name: true },
        },
      },
      orderBy: { createdAt: 'desc' },
    });

    res.json({ requests });
  } catch (error) {
    console.error('Error listing deletion requests:', error);
    res.status(500).json({ error: 'Falha ao listar solicitações de exclusão' });
  }
});

// Processar solicitação de exclusão (Admin only) -> Executar anonimização efetiva ou rejeitar
router.post('/deletion-requests/:id/process', authenticateToken, requireAdmin, async (req: AuthRequest, res: Response) => {
  try {
    const { id } = req.params;
    const { action, reason } = req.body; // action: 'ANONYMIZE' | 'REJECT' | 'CANCEL'

    if (!['ANONYMIZE', 'REJECT', 'CANCEL'].includes(action)) {
      return res.status(400).json({ error: 'Ação inválida. Use ANONYMIZE, REJECT ou CANCEL.' });
    }

    const request = await prisma.accountDeletionRequest.findUnique({
      where: { id: id as string },
      include: { user: true },
    });

    if (!request) {
      return res.status(404).json({ error: 'Solicitação de exclusão não encontrada' });
    }

    if (request.companyId !== req.user?.companyId && req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Forbidden: Acesso não autorizado a esta empresa' });
    }

    if (request.status !== 'PENDING_REVIEW') {
      return res.status(400).json({ error: `Solicitação já se encontra no status ${request.status}` });
    }

    if (action === 'REJECT' || action === 'CANCEL') {
      const updated = await prisma.accountDeletionRequest.update({
        where: { id: id as string },
        data: {
          status: action === 'REJECT' ? 'REJECTED' : 'CANCELLED',
          rejectionReason: reason || null,
          processedAt: new Date(),
          processedByUserId: req.user?.id,
        },
      });
      return res.json({ success: true, request: updated });
    }

    // Execução real da ANONIMIZAÇÃO dos dados elegíveis do operador
    const targetUserId = request.userId;
    const anonIdentifier = targetUserId.substring(0, 8);

    await prisma.$transaction([
      prisma.user.update({
        where: { id: targetUserId },
        data: {
          name: `Operador Anonimizado (${anonIdentifier})`,
          cpf: request.user.cpf ? `anon_${anonIdentifier}` : null,
          email: null,
          phone: null,
          emergencyPhone: null,
          address: null,
          rg: null,
          criminalRecordUrl: null,
          profilePhotoUrl: null,
          password: `$2b$10$ANONYMIZED_${crypto.randomBytes(16).toString('hex')}`,
          active: false,
          fcmToken: null,
          pixKey: null,
        },
      }),
      prisma.accountDeletionRequest.update({
        where: { id: id as string },
        data: {
          status: 'APPROVED_ANONYMIZED',
          processedAt: new Date(),
          processedByUserId: req.user?.id,
        },
      }),
    ]);

    res.json({
      success: true,
      message: 'Anonimização efetiva dos dados pessoais do operador executada com sucesso.',
      status: 'APPROVED_ANONYMIZED',
      userId: targetUserId,
    });
  } catch (error) {
    console.error('Error processing deletion request:', error);
    res.status(500).json({ error: 'Falha ao executar processamento da solicitação' });
  }
});

// ── ROTAS ADMINISTRATIVAS DE GESTÃO DE USUÁRIOS ──────────────────────────────

// Get all users (Admin only)
router.get('/', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), async (req: AuthRequest, res: Response) => {
  try {
    const requestedCompanyId =
      req.user?.role === 'SUPER_ADMIN' && typeof req.query.companyId === 'string' && req.query.companyId.trim()
        ? req.query.companyId.trim()
        : req.user?.companyId;
    if (!requestedCompanyId && req.user?.role !== 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Empresa não identificada' });
    }

    const users = await prisma.user.findMany({
      where: {
        ...(requestedCompanyId ? { companyId: requestedCompanyId } : {}),
        role: { not: 'SUPER_ADMIN' },
      },
      include: {
        team: true,
        currentCars: true, // Fetch assigned cars
      },
      orderBy: { createdAt: 'desc' }
    });
    
    // Remove passwords before sending to client
    const safeUsers = users.map(user => {
      const { password, ...safeUser } = user;
      return safeUser;
    });
    
    res.json(safeUsers);
  } catch (error) {
    res.status(500).json({ error: 'Failed to fetch users' });
  }
});

// Create user (Admin only)
router.post('/', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), safeUpload(upload.fields([{ name: 'profilePhoto', maxCount: 1 }, { name: 'criminalRecord', maxCount: 1 }])), async (req: AuthRequest, res: Response) => {
  try {
    const { name, password, role, teamId, cpf, rg, phone, emergencyPhone, address, usesOwnCar, carId, photographerCode: providedPhotographerCode, salesType } = req.body;
    const targetCompanyId =
      req.user?.role === 'SUPER_ADMIN' && typeof req.body?.companyId === 'string' && req.body.companyId.trim()
        ? req.body.companyId.trim()
        : req.user?.companyId;

    if (!targetCompanyId) return res.status(400).json({ error: 'Empresa não identificada' });
    if (!cpf) return res.status(400).json({ error: 'CPF is required' });
    if (!password) return res.status(400).json({ error: 'Password is required' });

    const sellerProfile = parseUserSellerCommissionProfile(req.body);
    
    const callerRole = req.user?.role || '';
    const callerRank = ROLE_RANK[callerRole] || 0;

    // Validação de Role e Bloqueio de Elevação de Privilégio
    const targetRole = role || 'OPERATOR';
    if (!VALID_ROLES.includes(targetRole)) {
      return res.status(400).json({ error: `Invalid role. Allowed: ${VALID_ROLES.join(', ')}` });
    }

    const targetRank = ROLE_RANK[targetRole] || 0;

    if (callerRole === 'COMPANY_ADMIN' && targetRole === 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Forbidden: COMPANY_ADMIN cannot create SUPER_ADMIN' });
    }

    if (callerRole === 'ADMIN' && targetRank >= ROLE_RANK.ADMIN) {
      return res.status(403).json({ error: 'Forbidden: ADMIN cannot create ADMIN, COMPANY_ADMIN or SUPER_ADMIN' });
    }

    // Validação de teamId pertencente à mesma empresa
    if (teamId && teamId !== 'null' && teamId !== '') {
      const team = await prisma.team.findFirst({
        where: { id: teamId, companyId: req.user?.companyId }
      });
      if (!team) {
        return res.status(400).json({ error: 'Time não pertence à sua empresa' });
      }
    }

    // Validação de carId pertencente à mesma empresa
    if (carId && carId !== 'null' && carId !== '') {
      const car = await prisma.car.findFirst({
        where: { id: carId, companyId: req.user?.companyId }
      });
      if (!car) {
        return res.status(400).json({ error: 'Veículo não pertence à sua empresa' });
      }
    }
    
    let profilePhotoUrl = null;
    let criminalRecordUrl = null;

    if (req.files) {
      const files = req.files as { [fieldname: string]: Express.Multer.File[] };
      if (files['profilePhoto'] && files['profilePhoto'].length > 0) {
        profilePhotoUrl = getUploadedFileUrl(files['profilePhoto'][0]);
      }
      if (files['criminalRecord'] && files['criminalRecord'].length > 0) {
        criminalRecordUrl = getUploadedFileUrl(files['criminalRecord'][0]);
      }
    }

    const hashedPassword = await bcrypt.hash(password, 10);
    
    let photographerCode = null;
    if (targetRole === 'PHOTOGRAPHER') {
      if (providedPhotographerCode && providedPhotographerCode.trim() !== '') {
        photographerCode = providedPhotographerCode.trim();
      } else {
        const lastPhotographer = await prisma.user.findFirst({
          where: { role: 'PHOTOGRAPHER', photographerCode: { not: null }, companyId: req.user?.companyId },
          orderBy: { photographerCode: 'desc' }
        });
        if (lastPhotographer && lastPhotographer.photographerCode) {
          const lastCodeInt = parseInt(lastPhotographer.photographerCode, 10);
          photographerCode = (!isNaN(lastCodeInt)) ? (lastCodeInt + 1).toString().padStart(4, '0') : '0001';
        } else {
          photographerCode = '0001';
        }
      }
    }
    
    const parsedBaseSalaryCents = (() => {
      if (req.body?.baseSalaryCents !== undefined && req.body?.baseSalaryCents !== null && String(req.body.baseSalaryCents).trim() !== '') {
        const n = Math.round(Number(req.body.baseSalaryCents));
        return Number.isFinite(n) && n >= 0 ? n : null;
      }
      if (req.body?.baseSalaryBrl !== undefined && req.body?.baseSalaryBrl !== null && String(req.body.baseSalaryBrl).trim() !== '') {
        const brl = Number(String(req.body.baseSalaryBrl).replace(',', '.'));
        return Number.isFinite(brl) && brl >= 0 ? Math.round(brl * 100) : null;
      }
      return null;
    })();

    const newUser = await prisma.user.create({
      data: { 
        name, 
        password: hashedPassword, 
        role: targetRole, 
        teamId: teamId || null,
        cpf: cpf || null,
        rg: rg || null,
        phone: phone || null,
        emergencyPhone: emergencyPhone || null,
        address: address || null,
        usesOwnCar: sellerProfile.usesOwnCar,
        sellerVehicleType: sellerProfile.sellerVehicleType,
        sellerBookProfile: sellerProfile.sellerBookProfile,
        salesType: salesType ? String(salesType).trim() : sellerProfile.salesType,
        baseSalaryCents: parsedBaseSalaryCents,
        profilePhotoUrl,
        criminalRecordUrl,
        photographerCode,
        companyId: targetCompanyId
      }
    });

    if (carId && carId !== 'null' && carId !== '') {
      await prisma.car.update({
        where: { id: carId },
        data: { currentUserId: newUser.id, status: 'IN_USE' }
      });
    }
    
    res.status(201).json({
      id: newUser.id,
      cpf: newUser.cpf,
      usesOwnCar: newUser.usesOwnCar,
      sellerVehicleType: newUser.sellerVehicleType,
      sellerBookProfile: newUser.sellerBookProfile,
      salesType: newUser.salesType,
    });
  } catch (error: any) {
    if (error?.status) {
      return res.status(error.status).json({ error: error.message });
    }
    console.error('Error creating user:', error);
    res.status(500).json({ error: 'Failed to create user. CPF might be in use.' });
  }
});

// Update user (Admin only)
router.put('/:id', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), safeUpload(upload.fields([{ name: 'profilePhoto', maxCount: 1 }, { name: 'criminalRecord', maxCount: 1 }])), async (req: AuthRequest, res: Response) => {
  try {
    const { id } = req.params;
    const { name, role, teamId, cpf, rg, phone, emergencyPhone, address, usesOwnCar, password, carId, photographerCode, salesType, pixKey } = req.body;

    const callerRole = req.user?.role || '';
    const callerRank = ROLE_RANK[callerRole] || 0;

    // Fetch existing user to verify permissions
    const existingUser = await prisma.user.findUnique({ where: { id: id as string } });
    if (!existingUser || (existingUser.companyId !== req.user?.companyId && req.user?.role !== 'SUPER_ADMIN')) {
      return res.status(404).json({ error: 'User not found' });
    }

    const existingRank = ROLE_RANK[existingUser.role] || 0;

    // ADMIN não pode alterar usuário com papel igual ou superior
    if (callerRole === 'ADMIN' && existingRank >= ROLE_RANK.ADMIN && req.user?.id !== id) {
      return res.status(403).json({ error: 'Forbidden: ADMIN cannot modify users with role ADMIN or above' });
    }

    // COMPANY_ADMIN não pode alterar SUPER_ADMIN
    if (callerRole === 'COMPANY_ADMIN' && existingUser.role === 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Forbidden: COMPANY_ADMIN cannot modify SUPER_ADMIN' });
    }

    // Bloqueio de auto-alteração de papel para ganho de privilégio
    if (role && role !== existingUser.role) {
      if (!VALID_ROLES.includes(role)) {
        return res.status(400).json({ error: `Invalid role. Allowed: ${VALID_ROLES.join(', ')}` });
      }
      if (req.user?.id === id && req.user.role !== 'SUPER_ADMIN') {
        return res.status(403).json({ error: 'Forbidden: Cannot change your own role' });
      }
      if (role === 'SUPER_ADMIN' && req.user?.role !== 'SUPER_ADMIN') {
        return res.status(403).json({ error: 'Forbidden: Only SUPER_ADMIN can promote to SUPER_ADMIN' });
      }
      const newRank = ROLE_RANK[role] || 0;
      if (callerRole === 'ADMIN' && newRank >= ROLE_RANK.ADMIN) {
        return res.status(403).json({ error: 'Forbidden: ADMIN cannot promote to ADMIN or above' });
      }
      if (callerRole === 'COMPANY_ADMIN' && role === 'SUPER_ADMIN') {
        return res.status(403).json({ error: 'Forbidden: COMPANY_ADMIN cannot promote to SUPER_ADMIN' });
      }
    }

    // Validação de teamId
    if (teamId && teamId !== 'null' && teamId !== '') {
      const team = await prisma.team.findFirst({
        where: { id: teamId, companyId: req.user?.companyId }
      });
      if (!team) {
        return res.status(400).json({ error: 'Time não pertence à sua empresa' });
      }
    }

    // Validação de carId
    if (carId && carId !== 'null' && carId !== '') {
      const car = await prisma.car.findFirst({
        where: { id: carId, companyId: req.user?.companyId }
      });
      if (!car) {
        return res.status(400).json({ error: 'Veículo não pertence à sua empresa' });
      }
    }

    let profilePhotoUrl = existingUser.profilePhotoUrl;
    let criminalRecordUrl = existingUser.criminalRecordUrl;

    if (req.files) {
      const files = req.files as { [fieldname: string]: Express.Multer.File[] };
      if (files['profilePhoto'] && files['profilePhoto'].length > 0) {
        profilePhotoUrl = getUploadedFileUrl(files['profilePhoto'][0]);
      }
      if (files['criminalRecord'] && files['criminalRecord'].length > 0) {
        criminalRecordUrl = getUploadedFileUrl(files['criminalRecord'][0]);
      }
    }

    const sellerProfile = parseUserSellerCommissionProfile(req.body, {
      usesOwnCar: existingUser.usesOwnCar,
      sellerVehicleType: existingUser.sellerVehicleType,
      sellerBookProfile: existingUser.sellerBookProfile,
      salesType: existingUser.salesType,
    });

    const updateData: any = {
      name,
      teamId: teamId || null,
      cpf: cpf || null,
      rg: rg || null,
      phone: phone || null,
      emergencyPhone: emergencyPhone || null,
      address: address || null,
      usesOwnCar: sellerProfile.usesOwnCar,
      sellerVehicleType: sellerProfile.sellerVehicleType,
      sellerBookProfile: sellerProfile.sellerBookProfile,
      salesType: sellerProfile.salesType,
      ...(pixKey !== undefined ? { pixKey: typeof pixKey === 'string' && pixKey.trim() !== '' ? pixKey.trim().slice(0, 140) : null } : {}),
      ...(req.body?.baseSalaryCents !== undefined || req.body?.baseSalaryBrl !== undefined
        ? {
            baseSalaryCents: (() => {
              if (req.body?.baseSalaryCents !== undefined) {
                if (req.body.baseSalaryCents === null || String(req.body.baseSalaryCents).trim() === '') return null;
                const n = Math.round(Number(req.body.baseSalaryCents));
                return Number.isFinite(n) && n >= 0 ? n : null;
              }
              if (req.body.baseSalaryBrl === null || String(req.body.baseSalaryBrl).trim() === '') return null;
              const brl = Number(String(req.body.baseSalaryBrl).replace(',', '.'));
              return Number.isFinite(brl) && brl >= 0 ? Math.round(brl * 100) : null;
            })(),
          }
        : {}),
      profilePhotoUrl,
      criminalRecordUrl
    };

    if (role) {
      updateData.role = role;
    }
    
    if (role === 'PHOTOGRAPHER' && photographerCode !== undefined) {
      updateData.photographerCode = photographerCode && photographerCode.trim() !== '' ? photographerCode.trim() : null;
    }

    if (password && password.trim() !== '') {
      updateData.password = await bcrypt.hash(password, 10);
    }

    const updatedUser = await prisma.user.update({
      where: { id: id as string },
      data: updateData
    });

    if (carId !== undefined) {
      // Clear previous car assignments for this user
      await prisma.car.updateMany({
        where: { currentUserId: id as string },
        data: { currentUserId: null, status: 'AVAILABLE' }
      });
      // Assign new car if valid
      if (carId && carId !== 'null' && carId !== '') {
        await prisma.car.update({
          where: { id: carId },
          data: { currentUserId: id as string, status: 'IN_USE' }
        });
      }
    }

    res.json({
      id: updatedUser.id,
      email: updatedUser.email,
      usesOwnCar: updatedUser.usesOwnCar,
      sellerVehicleType: updatedUser.sellerVehicleType,
      sellerBookProfile: updatedUser.sellerBookProfile,
      salesType: updatedUser.salesType,
    });
  } catch (error: any) {
    if (error?.status) {
      return res.status(error.status).json({ error: error.message });
    }
    console.error('Error updating user:', error);
    res.status(500).json({ error: 'Failed to update user' });
  }
});

async function handleSellerPreventiveBlockChange(
  req: AuthRequest,
  res: Response,
  shouldBlock: boolean
) {
  try {
    const targetId = String(req.params.id || '').trim();
    const companyId = req.user?.companyId;
    const authorId = req.user?.id;
    const rawReason = req.body?.reason ?? req.body?.sellerBlockedReason;
    const cleanReason = typeof rawReason === 'string' ? rawReason.trim() : '';

    if (!authorId || (!companyId && req.user?.role !== 'SUPER_ADMIN')) {
      return res.status(403).json({ error: 'Empresa ou usuário administrador não identificado.' });
    }

    if (cleanReason.length < 5) {
      return res.status(400).json({
        error: 'Justificativa é obrigatória para alterar bloqueio preventivo (mínimo 5 caracteres).',
        code: 'AUDIT_REASON_REQUIRED',
      });
    }

    const targetUser = await prisma.user.findFirst({
      where: {
        id: targetId,
        ...(req.user?.role !== 'SUPER_ADMIN' ? { companyId } : {}),
      },
      select: {
        id: true,
        companyId: true,
        name: true,
        role: true,
        sellerBlocked: true,
        sellerBlockedReason: true,
      },
    });

    if (!targetUser) {
      return res.status(404).json({ error: 'Usuário não encontrado na empresa.' });
    }

    const targetCompanyId = targetUser.companyId || companyId!;
    const now = new Date();

    const updatedUser = await prisma.$transaction(async (tx) => {
      const updated = await tx.user.update({
        where: { id: targetUser.id },
        data: {
          sellerBlocked: shouldBlock,
          sellerBlockedReason: shouldBlock ? cleanReason : null,
          sellerBlockedAt: shouldBlock ? now : null,
          sellerBlockedByUserId: shouldBlock ? authorId : null,
        },
        select: {
          id: true,
          name: true,
          role: true,
          sellerBlocked: true,
          sellerBlockedReason: true,
          sellerBlockedAt: true,
          sellerBlockedByUserId: true,
        },
      });

      await recordOperationalAuditEvent(
        {
          companyId: targetCompanyId,
          category: 'CONDITIONS',
          action: shouldBlock
            ? 'SELLER_PREVENTIVE_BLOCK_APPLIED'
            : 'SELLER_PREVENTIVE_BLOCK_REMOVED',
          entityType: 'SELLER',
          entityReference: targetUser.id,
          entityId: targetUser.id,
          previousValues: {
            sellerBlocked: targetUser.sellerBlocked,
            sellerBlockedReason: targetUser.sellerBlockedReason,
          },
          newValues: {
            sellerBlocked: shouldBlock,
            reason: cleanReason,
          },
          reason: shouldBlock
            ? `Bloqueio preventivo administrativo aplicado: ${cleanReason}`
            : `Desbloqueio preventivo administrativo concedido: ${cleanReason}`,
          authorUserId: authorId,
          authorName: req.user?.name || 'Administrador',
          authorRole: req.user?.role || 'ADMIN',
          ipAddress: (req.ip || req.socket?.remoteAddress || null) as string | null,
        },
        tx
      );

      return updated;
    });

    return res.json({
      success: true,
      user: updatedUser,
    });
  } catch (error: any) {
    console.error('Error toggling seller preventive block:', error);
    return res.status(500).json({ error: 'Falha ao atualizar bloqueio preventivo do vendedor.' });
  }
}

router.post('/:id/unblock', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), async (req: AuthRequest, res: Response) => {
  return handleSellerPreventiveBlockChange(req, res, false);
});

router.post('/:id/block', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), async (req: AuthRequest, res: Response) => {
  return handleSellerPreventiveBlockChange(req, res, true);
});

// Delete user (Admin only)
router.delete('/:id', authenticateToken, requireAdmin, requireCompanyFeature('funcionariosEquipes'), async (req: AuthRequest, res: Response) => {
  try {
    const { id } = req.params;
    
    if (req.user?.id === id) {
      return res.status(400).json({ error: 'Cannot delete your own account' });
    }

    const callerRole = req.user?.role || '';
    const existingUser = await prisma.user.findUnique({ where: { id: id as string } });
    if (!existingUser || (existingUser.companyId !== req.user?.companyId && req.user?.role !== 'SUPER_ADMIN')) {
      return res.status(404).json({ error: 'User not found' });
    }

    const existingRank = ROLE_RANK[existingUser.role] || 0;
    if (callerRole === 'ADMIN' && existingRank >= ROLE_RANK.ADMIN) {
      return res.status(403).json({ error: 'Forbidden: ADMIN cannot delete users with role ADMIN or above' });
    }

    if (callerRole === 'COMPANY_ADMIN' && existingUser.role === 'SUPER_ADMIN') {
      return res.status(403).json({ error: 'Forbidden: COMPANY_ADMIN cannot delete SUPER_ADMIN' });
    }
    
    try {
      await prisma.user.delete({ where: { id: id as string } });
      res.json({ message: 'User deleted successfully' });
    } catch (delErr: any) {
      if (delErr?.code === 'P2003') {
        // Usuário possui histórico operacional/financeiro: realiza soft-delete (desativação) para preservar auditoria
        await prisma.user.update({
          where: { id: id as string },
          data: { active: false },
        });
        res.json({
          message: 'Usuário desativado (possui histórico financeiro/operacional vinculado).',
          softDeleted: true,
        });
        return;
      }
      throw delErr;
    }
  } catch (error) {
    res.status(500).json({ error: 'Failed to delete user' });
  }
});

export default router;
