import bcrypt from 'bcrypt';
import { prisma, Prisma } from './prisma';
import { recordOperationalAuditEvent } from './operationalAuditService';

export const COMPANY_ADMIN_ROLES = ['ADMIN', 'COMPANY_ADMIN'];

export interface SanitizedCompanyAdmin {
  id: string;
  name: string;
  cpf: string | null;
  email: string | null;
  role: string;
  active: boolean;
  createdAt: Date;
  updatedAt: Date;
}

export interface CompanyAdminSummary {
  primaryAdmin: {
    id: string;
    name: string;
    cpf: string | null;
    email: string | null;
    active: boolean;
  } | null;
  primaryAdminName: string | null;
  primaryAdminCpf: string | null;
  primaryAdminEmail: string | null;
  adminsCount: number;
}

export interface ValidatedInitialAdminInput {
  name: string;
  cpf: string | null;
  email: string | null;
  password: string;
}

export interface AdminActorContext {
  userId: string;
  userName: string;
  ipAddress?: string | null;
}

function normalizeCpfInput(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  const digits = trimmed.replace(/\D/g, '');
  // Se o valor parece um CPF formatado (somente dígitos e pontuação), salva apenas dígitos
  if (digits.length > 0 && /^[\d.\-\s/]+$/.test(trimmed)) {
    return digits;
  }
  return trimmed;
}

function normalizeEmailInput(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim().toLowerCase();
  if (!trimmed) return null;
  return trimmed;
}

function sanitizeAdmin(user: {
  id: string;
  name: string;
  cpf: string | null;
  email: string | null;
  role: string;
  active: boolean;
  createdAt: Date;
  updatedAt: Date;
}): SanitizedCompanyAdmin {
  return {
    id: user.id,
    name: user.name,
    cpf: user.cpf || null,
    email: user.email || null,
    role: user.role,
    active: user.active,
    createdAt: user.createdAt,
    updatedAt: user.updatedAt,
  };
}

async function assertUniqueCredentials(
  params: { cpf: string | null; email: string | null; excludeUserId?: string }
): Promise<void> {
  if (params.cpf) {
    const existingCpf = await prisma.user.findUnique({
      where: { cpf: params.cpf },
      select: { id: true },
    });
    if (existingCpf && existingCpf.id !== params.excludeUserId) {
      throw {
        status: 409,
        code: 'ADMIN_CPF_ALREADY_EXISTS',
        message: 'Já existe um usuário cadastrado com este CPF de login.',
      };
    }
  }

  if (params.email) {
    const existingEmail = await prisma.user.findFirst({
      where: {
        email: { equals: params.email, mode: 'insensitive' },
        ...(params.excludeUserId ? { id: { not: params.excludeUserId } } : {}),
      },
      select: { id: true },
    });
    if (existingEmail) {
      throw {
        status: 409,
        code: 'ADMIN_EMAIL_ALREADY_EXISTS',
        message: 'Já existe um usuário cadastrado com este e-mail de login.',
      };
    }
  }
}

/**
 * Valida os campos opcionais de criação do Admin inicial no cadastro da empresa.
 * Retorna `null` se nenhum campo de admin foi enviado (100% retrocompatível).
 */
export async function validateInitialAdminInput(
  body: any
): Promise<ValidatedInitialAdminInput | null> {
  const rawName = typeof body?.adminName === 'string' ? body.adminName.trim() : '';
  const rawCpf = normalizeCpfInput(body?.adminCpf);
  const rawEmail = normalizeEmailInput(body?.adminEmail);
  const rawPassword = typeof body?.adminPassword === 'string' ? body.adminPassword.trim() : '';

  const hasAnyField = Boolean(rawName || rawCpf || rawEmail || rawPassword);
  if (!hasAnyField) return null;

  if (rawName.length < 2) {
    throw {
      status: 400,
      code: 'ADMIN_NAME_REQUIRED',
      message: 'Informe o nome completo do administrador inicial (mínimo 2 caracteres).',
    };
  }
  if (!rawCpf && !rawEmail) {
    throw {
      status: 400,
      code: 'ADMIN_LOGIN_REQUIRED',
      message: 'Informe o CPF ou o e-mail de login do administrador inicial.',
    };
  }
  if (rawEmail && !rawEmail.includes('@')) {
    throw {
      status: 400,
      code: 'ADMIN_EMAIL_INVALID',
      message: 'E-mail do administrador inicial inválido.',
    };
  }
  if (rawPassword.length < 6) {
    throw {
      status: 400,
      code: 'ADMIN_PASSWORD_TOO_SHORT',
      message: 'A senha do administrador inicial deve ter pelo menos 6 caracteres.',
    };
  }

  await assertUniqueCredentials({ cpf: rawCpf, email: rawEmail });

  return {
    name: rawName,
    cpf: rawCpf,
    email: rawEmail,
    password: rawPassword,
  };
}

/**
 * Cria o administrador inicial dentro de uma transação Prisma.
 */
export async function createInitialCompanyAdminTx(
  tx: Prisma.TransactionClient,
  companyId: string,
  input: ValidatedInitialAdminInput
): Promise<SanitizedCompanyAdmin> {
  const passwordHash = await bcrypt.hash(input.password, 10);
  const created = await tx.user.create({
    data: {
      name: input.name,
      cpf: input.cpf,
      email: input.email,
      password: passwordHash,
      role: 'ADMIN',
      active: true,
      companyId,
    },
  });
  return sanitizeAdmin(created);
}

/**
 * Retorna um mapa companyId -> resumo de administradores (sem queries N+1).
 */
export async function getCompaniesAdminSummaries(
  companyIds: string[]
): Promise<Map<string, CompanyAdminSummary>> {
  const map = new Map<string, CompanyAdminSummary>();
  if (companyIds.length === 0) return map;

  const admins = await prisma.user.findMany({
    where: {
      companyId: { in: companyIds },
      role: { in: COMPANY_ADMIN_ROLES },
    },
    select: {
      id: true,
      companyId: true,
      name: true,
      cpf: true,
      email: true,
      active: true,
      createdAt: true,
    },
    orderBy: [{ active: 'desc' }, { createdAt: 'asc' }],
  });

  const grouped = new Map<string, typeof admins>();
  for (const adm of admins) {
    if (!adm.companyId) continue;
    const list = grouped.get(adm.companyId) || [];
    list.push(adm);
    grouped.set(adm.companyId, list);
  }

  for (const cid of companyIds) {
    const list = grouped.get(cid) || [];
    const primary = list[0] || null;
    map.set(cid, {
      primaryAdmin: primary
        ? {
            id: primary.id,
            name: primary.name,
            cpf: primary.cpf || null,
            email: primary.email || null,
            active: primary.active,
          }
        : null,
      primaryAdminName: primary?.name || null,
      primaryAdminCpf: primary?.cpf || null,
      primaryAdminEmail: primary?.email || null,
      adminsCount: list.length,
    });
  }

  return map;
}

export async function listCompanyAdmins(companyId: string): Promise<SanitizedCompanyAdmin[]> {
  const company = await prisma.company.findUnique({
    where: { id: companyId },
    select: { id: true },
  });
  if (!company) {
    throw { status: 404, code: 'COMPANY_NOT_FOUND', message: 'Empresa não encontrada.' };
  }

  const users = await prisma.user.findMany({
    where: {
      companyId,
      role: { in: COMPANY_ADMIN_ROLES },
    },
    orderBy: [{ active: 'desc' }, { createdAt: 'asc' }],
  });
  return users.map(sanitizeAdmin);
}

export async function createCompanyAdmin(
  companyId: string,
  body: any,
  actor: AdminActorContext
): Promise<SanitizedCompanyAdmin> {
  const company = await prisma.company.findUnique({
    where: { id: companyId },
    select: { id: true, name: true },
  });
  if (!company) {
    throw { status: 404, code: 'COMPANY_NOT_FOUND', message: 'Empresa não encontrada.' };
  }

  const name = String(body?.name ?? body?.adminName ?? '').trim();
  const cpf = normalizeCpfInput(body?.cpf ?? body?.adminCpf);
  const email = normalizeEmailInput(body?.email ?? body?.adminEmail);
  const password = String(body?.password ?? body?.adminPassword ?? '').trim();

  if (name.length < 2) {
    throw { status: 400, code: 'ADMIN_NAME_REQUIRED', message: 'Nome do administrador é obrigatório.' };
  }
  if (!cpf && !email) {
    throw {
      status: 400,
      code: 'ADMIN_LOGIN_REQUIRED',
      message: 'Informe ao menos CPF ou e-mail de login do administrador.',
    };
  }
  if (email && !email.includes('@')) {
    throw { status: 400, code: 'ADMIN_EMAIL_INVALID', message: 'E-mail inválido.' };
  }
  if (password.length < 6) {
    throw {
      status: 400,
      code: 'ADMIN_PASSWORD_TOO_SHORT',
      message: 'A senha deve ter pelo menos 6 caracteres.',
    };
  }

  await assertUniqueCredentials({ cpf, email });

  const passwordHash = await bcrypt.hash(password, 10);
  const created = await prisma.user.create({
    data: {
      name,
      cpf,
      email,
      password: passwordHash,
      role: 'ADMIN',
      active: true,
      companyId: company.id,
    },
  });

  await recordOperationalAuditEvent({
    companyId: company.id,
    category: 'GOVERNANCE',
    action: 'COMPANY_ADMIN_CREATED',
    entityType: 'USER',
    entityReference: created.name,
    entityId: created.id,
    previousValues: null,
    newValues: { id: created.id, name: created.name, cpf: created.cpf, email: created.email, role: created.role },
    reason: 'Cadastro de administrador da empresa pelo SuperAdmin',
    authorUserId: actor.userId,
    authorName: actor.userName,
    authorRole: 'SUPER_ADMIN',
    ipAddress: actor.ipAddress || null,
  });

  return sanitizeAdmin(created);
}

export async function updateCompanyAdmin(
  companyId: string,
  userId: string,
  body: any,
  actor: AdminActorContext
): Promise<SanitizedCompanyAdmin> {
  const existing = await prisma.user.findFirst({
    where: { id: userId, companyId },
  });
  if (!existing) {
    throw { status: 404, code: 'ADMIN_NOT_FOUND', message: 'Administrador não encontrado nesta empresa.' };
  }
  if (existing.role === 'SUPER_ADMIN') {
    throw {
      status: 403,
      code: 'SUPER_ADMIN_PROTECTED',
      message: 'Usuários SUPER_ADMIN não podem ser alterados por esta rota.',
    };
  }
  if (!COMPANY_ADMIN_ROLES.includes(existing.role)) {
    throw {
      status: 400,
      code: 'USER_NOT_COMPANY_ADMIN',
      message: 'O usuário informado não é um administrador da empresa.',
    };
  }

  const nextName =
    body?.name !== undefined || body?.adminName !== undefined
      ? String(body?.name ?? body?.adminName ?? '').trim()
      : existing.name;
  if (nextName.length < 2) {
    throw { status: 400, code: 'ADMIN_NAME_REQUIRED', message: 'Nome do administrador é obrigatório.' };
  }

  const hasCpfField = body?.cpf !== undefined || body?.adminCpf !== undefined;
  const hasEmailField = body?.email !== undefined || body?.adminEmail !== undefined;
  const nextCpf = hasCpfField ? normalizeCpfInput(body?.cpf ?? body?.adminCpf) : existing.cpf;
  const nextEmail = hasEmailField ? normalizeEmailInput(body?.email ?? body?.adminEmail) : existing.email;

  if (!nextCpf && !nextEmail) {
    throw {
      status: 400,
      code: 'ADMIN_LOGIN_REQUIRED',
      message: 'O administrador precisa manter pelo menos CPF ou e-mail de login.',
    };
  }
  if (nextEmail && !nextEmail.includes('@')) {
    throw { status: 400, code: 'ADMIN_EMAIL_INVALID', message: 'E-mail inválido.' };
  }

  await assertUniqueCredentials({ cpf: nextCpf, email: nextEmail, excludeUserId: existing.id });

  const rawPassword =
    typeof (body?.password ?? body?.adminPassword) === 'string'
      ? String(body?.password ?? body?.adminPassword).trim()
      : '';
  let passwordUpdateData: Record<string, any> = {};
  const passwordChanged = rawPassword.length > 0;
  if (passwordChanged) {
    if (rawPassword.length < 6) {
      throw {
        status: 400,
        code: 'ADMIN_PASSWORD_TOO_SHORT',
        message: 'A nova senha deve ter pelo menos 6 caracteres.',
      };
    }
    passwordUpdateData = {
      password: await bcrypt.hash(rawPassword, 10),
      activeSessionId: null,
      activeDeviceId: null,
      passwordResetAt: new Date(),
    };
  }

  const nextActive = typeof body?.active === 'boolean' ? body.active : existing.active;
  const revokeIfDeactivated = !nextActive
    ? { activeSessionId: null, activeDeviceId: null }
    : {};

  const updated = await prisma.user.update({
    where: { id: existing.id },
    data: {
      name: nextName,
      cpf: nextCpf,
      email: nextEmail,
      active: nextActive,
      ...passwordUpdateData,
      ...revokeIfDeactivated,
    },
  });

  await recordOperationalAuditEvent({
    companyId,
    category: 'GOVERNANCE',
    action: 'COMPANY_ADMIN_UPDATED',
    entityType: 'USER',
    entityReference: updated.name,
    entityId: updated.id,
    previousValues: {
      name: existing.name,
      cpf: existing.cpf,
      email: existing.email,
      active: existing.active,
    },
    newValues: {
      name: updated.name,
      cpf: updated.cpf,
      email: updated.email,
      active: updated.active,
      passwordChanged,
    },
    reason: passwordChanged
      ? 'Edição de administrador e redefinição de senha pelo SuperAdmin'
      : 'Edição de cadastro de administrador pelo SuperAdmin',
    authorUserId: actor.userId,
    authorName: actor.userName,
    authorRole: 'SUPER_ADMIN',
    ipAddress: actor.ipAddress || null,
  });

  return sanitizeAdmin(updated);
}

export async function deleteCompanyAdmin(
  companyId: string,
  userId: string,
  actor: AdminActorContext
): Promise<{
  success: true;
  deleted: boolean;
  deactivated: boolean;
  message: string;
  adminId: string;
}> {
  const existing = await prisma.user.findFirst({
    where: { id: userId, companyId },
  });
  if (!existing) {
    throw { status: 404, code: 'ADMIN_NOT_FOUND', message: 'Administrador não encontrado nesta empresa.' };
  }
  if (existing.role === 'SUPER_ADMIN') {
    throw {
      status: 403,
      code: 'SUPER_ADMIN_PROTECTED',
      message: 'Usuários SUPER_ADMIN nunca podem ser excluídos.',
    };
  }
  if (!COMPANY_ADMIN_ROLES.includes(existing.role)) {
    throw {
      status: 400,
      code: 'USER_NOT_COMPANY_ADMIN',
      message: 'O usuário informado não é um administrador da empresa.',
    };
  }

  try {
    await prisma.user.delete({ where: { id: existing.id } });
    await recordOperationalAuditEvent({
      companyId,
      category: 'GOVERNANCE',
      action: 'COMPANY_ADMIN_DELETED',
      entityType: 'USER',
      entityReference: existing.name,
      entityId: existing.id,
      previousValues: {
        id: existing.id,
        name: existing.name,
        cpf: existing.cpf,
        email: existing.email,
      },
      newValues: { deleted: true },
      reason: 'Exclusão de administrador da empresa pelo SuperAdmin',
      authorUserId: actor.userId,
      authorName: actor.userName,
      authorRole: 'SUPER_ADMIN',
      ipAddress: actor.ipAddress || null,
    });
    return {
      success: true,
      deleted: true,
      deactivated: false,
      message: 'Administrador excluído com sucesso.',
      adminId: existing.id,
    };
  } catch (err: any) {
    if (err?.code === 'P2003') {
      await prisma.user.update({
        where: { id: existing.id },
        data: {
          active: false,
          activeSessionId: null,
          activeDeviceId: null,
        },
      });
      await recordOperationalAuditEvent({
        companyId,
        category: 'GOVERNANCE',
        action: 'COMPANY_ADMIN_DEACTIVATED',
        entityType: 'USER',
        entityReference: existing.name,
        entityId: existing.id,
        previousValues: { active: existing.active },
        newValues: { active: false, softDeletedDueToFk: true },
        reason: 'Desativação segura de administrador com histórico vinculado pelo SuperAdmin',
        authorUserId: actor.userId,
        authorName: actor.userName,
        authorRole: 'SUPER_ADMIN',
        ipAddress: actor.ipAddress || null,
      });
      return {
        success: true,
        deleted: false,
        deactivated: true,
        message:
          'Administrador possui registros históricos vinculados e foi desativado com revogação imediata de acesso.',
        adminId: existing.id,
      };
    }
    throw err;
  }
}
