import crypto from 'crypto';
import { DeleteObjectCommand } from '@aws-sdk/client-s3';
import { Prisma } from '@prisma/client';
import { prisma } from './prisma';
import { s3, uploadBufferViaPresignedUrl } from '../middleware/upload';
import { isExternalServicesDisabled } from '../utils/externalServices';
import { recordOperationalAuditEvent } from './operationalAuditService';

export type FinancialPdfDocumentType =
  | 'ADVANCE_RECEIPT'
  | 'OCCURRENCE_DEDUCTION'
  | 'MONTHLY_CLOSING'
  | 'DEBT_SETTLEMENT';

export const PDF_RETENTION_DAYS = 365;
const SAO_PAULO_OFFSET_MS = -3 * 60 * 60 * 1000;

function formatBrtDateTime(d: Date): string {
  const br = new Date(d.getTime() + SAO_PAULO_OFFSET_MS);
  const dd = String(br.getUTCDate()).padStart(2, '0');
  const mm = String(br.getUTCMonth() + 1).padStart(2, '0');
  const yyyy = br.getUTCFullYear();
  const hh = String(br.getUTCHours()).padStart(2, '0');
  const mi = String(br.getUTCMinutes()).padStart(2, '0');
  return `${dd}/${mm}/${yyyy} ${hh}:${mi} BRT`;
}

export function formatBrlFromCents(cents: number): string {
  const sign = cents < 0 ? '-' : '';
  const abs = Math.abs(Math.round(cents)) / 100;
  return `${sign}R$ ${abs.toFixed(2).replace('.', ',')}`;
}

/**
 * Converte texto UTF-8 (incluindo acentos PT-BR) para escape seguro em PDF WinAnsiEncoding (Latin-1).
 */
function escapePdfText(raw: string): string {
  const cleaned = String(raw || '')
    .replace(/\r?\n/g, ' ')
    .replace(/[\u2013\u2014]/g, '-')
    .replace(/[\u2018\u2019]/g, "'")
    .replace(/[\u201C\u201D]/g, '"')
    .replace(/\u2022/g, '*');
  let out = '';
  for (let i = 0; i < cleaned.length; i++) {
    const code = cleaned.charCodeAt(i);
    if (code === 0x28 || code === 0x29 || code === 0x5c) {
      out += '\\' + cleaned[i];
    } else if (code >= 32 && code <= 126) {
      out += cleaned[i];
    } else if (code >= 160 && code <= 255) {
      out += '\\' + code.toString(8).padStart(3, '0');
    } else {
      out += ' ';
    }
  }
  return out;
}

function wrapTextLines(text: string, maxChars: number): string[] {
  const words = String(text || '').trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return [''];
  const lines: string[] = [];
  let current = '';
  for (const w of words) {
    if (!current) {
      current = w;
    } else if (current.length + 1 + w.length <= maxChars) {
      current += ' ' + w;
    } else {
      lines.push(current);
      current = w;
    }
  }
  if (current) lines.push(current);
  return lines;
}

export interface StructuredPdfSpec {
  companyName: string;
  companyCnpj?: string | null;
  documentTitle: string;
  documentSubtitle?: string | null;
  protocolCode: string;
  issuedAt: Date;
  sections: Array<{
    heading: string;
    rows: Array<{ label: string; value: string }>;
  }>;
  legalClause?: string | null;
  signatureInfo?: {
    signed: boolean;
    signerName?: string | null;
    signedAt?: Date | null;
    signedIp?: string | null;
    signatureHash?: string | null;
    statusLabel?: string | null;
  };
}

/**
 * Gerador nativo PDF 1.4 (sem dependências externas) produzindo arquivo PDF real,
 * multi-página quando necessário, legível em Android, iOS, Chrome, Adobe e WhatsApp.
 */
export function buildStructuredFinancialPdfBuffer(spec: StructuredPdfSpec): Buffer {
  const pageWidth = 595; // A4 portrait pts
  const pageHeight = 842;
  const marginX = 44;
  const pages: string[][] = [[]];
  let pageIdx = 0;
  let cursorY = pageHeight - 54;

  const pushCmd = (cmd: string) => {
    pages[pageIdx].push(cmd);
  };

  const ensureSpace = (neededPts: number) => {
    if (cursorY - neededPts < 56) {
      pages.push([]);
      pageIdx += 1;
      cursorY = pageHeight - 54;
    }
  };

  const drawText = (
    text: string,
    x: number,
    y: number,
    size: number,
    bold = false,
    gray = 0.1
  ) => {
    const fontRef = bold ? '/F2' : '/F1';
    pushCmd(
      `BT ${fontRef} ${size} Tf ${gray.toFixed(2)} g 1 0 0 1 ${x.toFixed(1)} ${y.toFixed(
        1
      )} Tm (${escapePdfText(text)}) Tj ET`
    );
  };

  const drawRule = (y: number, gray = 0.8) => {
    pushCmd(
      `q ${gray.toFixed(2)} G 0.7 w ${marginX} ${y.toFixed(1)} m ${(pageWidth - marginX).toFixed(
        1
      )} ${y.toFixed(1)} l S Q`
    );
  };

  // Cabeçalho institucional
  pushCmd(
    `q 0.09 0.05 0.16 rg ${marginX} ${(pageHeight - 96).toFixed(1)} ${(
      pageWidth -
      marginX * 2
    ).toFixed(1)} 52 re f Q`
  );
  pushCmd(
    `BT /F2 14 Tf 1 1 1 rg 1 0 0 1 ${(marginX + 14).toFixed(1)} ${(pageHeight - 66).toFixed(
      1
    )} Tm (${escapePdfText(spec.documentTitle)}) Tj ET`
  );
  const subLine = `${spec.companyName}${
    spec.companyCnpj ? ` • CNPJ: ${spec.companyCnpj}` : ''
  } • Protocolo: ${spec.protocolCode}`;
  pushCmd(
    `BT /F1 9 Tf 0.85 0.80 0.96 rg 1 0 0 1 ${(marginX + 14).toFixed(1)} ${(
      pageHeight - 83
    ).toFixed(1)} Tm (${escapePdfText(subLine)}) Tj ET`
  );

  cursorY = pageHeight - 116;
  if (spec.documentSubtitle) {
    drawText(spec.documentSubtitle, marginX, cursorY, 10, true, 0.25);
    cursorY -= 16;
  }
  drawText(
    `Emitido em: ${formatBrtDateTime(spec.issuedAt)} • Retencao oficial: ${PDF_RETENTION_DAYS} dias`,
    marginX,
    cursorY,
    8.5,
    false,
    0.42
  );
  cursorY -= 14;
  drawRule(cursorY, 0.78);
  cursorY -= 18;

  // Seções estruturadas
  for (const section of spec.sections) {
    ensureSpace(44);
    drawText(section.heading.toUpperCase(), marginX, cursorY, 10, true, 0.18);
    cursorY -= 6;
    drawRule(cursorY, 0.85);
    cursorY -= 14;

    for (const row of section.rows) {
      const wrappedVal = wrapTextLines(row.value, 58);
      ensureSpace(15 * wrappedVal.length + 6);
      drawText(`${row.label}:`, marginX, cursorY, 9.5, true, 0.22);
      for (let i = 0; i < wrappedVal.length; i++) {
        drawText(wrappedVal[i], marginX + 165, cursorY - i * 13, 9.5, false, 0.12);
      }
      cursorY -= 14 * wrappedVal.length + 3;
    }
    cursorY -= 8;
  }

  // Cláusula legal / ciência
  if (spec.legalClause) {
    const clauseLines = wrapTextLines(spec.legalClause, 86);
    ensureSpace(14 * clauseLines.length + 26);
    drawRule(cursorY, 0.82);
    cursorY -= 14;
    drawText('TERMO DE CIENCIA E AUTORIZACAO:', marginX, cursorY, 9, true, 0.2);
    cursorY -= 13;
    for (const line of clauseLines) {
      drawText(line, marginX, cursorY, 8.5, false, 0.28);
      cursorY -= 12;
    }
    cursorY -= 8;
  }

  // Bloco de assinatura digital verificada
  if (spec.signatureInfo) {
    ensureSpace(88);
    drawRule(cursorY, 0.75);
    cursorY -= 16;
    const sigTitle = spec.signatureInfo.signed
      ? 'ASSINATURA DIGITAL COLETADA E VALIDADA NO APLICATIVO LUMORA'
      : `STATUS DA ASSINATURA: ${spec.signatureInfo.statusLabel || 'PENDENTE'}`;
    drawText(sigTitle, marginX, cursorY, 9.5, true, 0.12);
    cursorY -= 15;
    if (spec.signatureInfo.signerName) {
      drawText(`Assinante: ${spec.signatureInfo.signerName}`, marginX, cursorY, 9, false, 0.18);
      cursorY -= 13;
    }
    if (spec.signatureInfo.signedAt) {
      drawText(
        `Data/Hora da Assinatura: ${formatBrtDateTime(spec.signatureInfo.signedAt)}${
          spec.signatureInfo.signedIp ? ` • IP: ${spec.signatureInfo.signedIp}` : ''
        }`,
        marginX,
        cursorY,
        8.5,
        false,
        0.28
      );
      cursorY -= 13;
    }
    if (spec.signatureInfo.signatureHash) {
      drawText(
        `Selo Criptografico SHA-256 da Assinatura: ${spec.signatureInfo.signatureHash}`,
        marginX,
        cursorY,
        7.5,
        false,
        0.35
      );
      cursorY -= 12;
    }
  }

  // Rodapé em todas as páginas
  for (let p = 0; p < pages.length; p++) {
    const footer = `Lumora System • Documento arquivado por ${PDF_RETENTION_DAYS} dias para ambas as partes • Pagina ${
      p + 1
    }/${pages.length}`;
    pages[p].push(
      `BT /F1 8 Tf 0.48 g 1 0 0 1 ${marginX} 26 Tm (${escapePdfText(footer)}) Tj ET`
    );
  }

  // Montar estrutura PDF 1.4
  const objects: string[] = [];
  // Obj 1: Catalog
  objects.push('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  // Obj 2: Pages (preenchido abaixo)
  const pageObjNumbers: number[] = [];
  const firstPageObjNum = 5;
  for (let i = 0; i < pages.length; i++) {
    pageObjNumbers.push(firstPageObjNum + i * 2);
  }
  objects.push(
    `2 0 obj\n<< /Type /Pages /Kids [${pageObjNumbers.map((n) => `${n} 0 R`).join(' ')}] /Count ${
      pages.length
    } >>\nendobj\n`
  );
  // Obj 3: Font Helvetica (WinAnsiEncoding)
  objects.push(
    '3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>\nendobj\n'
  );
  // Obj 4: Font Helvetica-Bold
  objects.push(
    '4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>\nendobj\n'
  );

  for (let i = 0; i < pages.length; i++) {
    const pageNum = firstPageObjNum + i * 2;
    const contentNum = pageNum + 1;
    const streamStr = pages[i].join('\n');
    const streamLen = Buffer.byteLength(streamStr, 'latin1');
    objects.push(
      `${pageNum} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageWidth} ${pageHeight}] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${contentNum} 0 R >>\nendobj\n`
    );
    objects.push(
      `${contentNum} 0 obj\n<< /Length ${streamLen} >>\nstream\n${streamStr}\nendstream\nendobj\n`
    );
  }

  let pdfStr = '%PDF-1.4\n';
  const offsets: number[] = [0];
  for (const obj of objects) {
    offsets.push(Buffer.byteLength(pdfStr, 'latin1'));
    pdfStr += obj;
  }
  const xrefPos = Buffer.byteLength(pdfStr, 'latin1');
  pdfStr += `xref\n0 ${objects.length + 1}\n`;
  pdfStr += '0000000000 65535 f \n';
  for (let i = 1; i < offsets.length; i++) {
    pdfStr += `${String(offsets[i]).padStart(10, '0')} 00000 n \n`;
  }
  pdfStr += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefPos}\n%%EOF\n`;
  return Buffer.from(pdfStr, 'latin1');
}

export async function archiveFinancialPdf(params: {
  companyId: string;
  userId?: string | null;
  documentType: FinancialPdfDocumentType;
  referenceId?: string | null;
  title: string;
  employeeName: string;
  referenceDate?: Date;
  amountCents?: number | null;
  createdById?: string | null;
  spec: StructuredPdfSpec;
  metadata?: Record<string, unknown> | null;
  tx?: Prisma.TransactionClient;
}) {
  const pdfBuffer = buildStructuredFinancialPdfBuffer(params.spec);
  const sha256 = crypto.createHash('sha256').update(pdfBuffer).digest('hex').toUpperCase();
  const sizeBytes = pdfBuffer.length;
  const now = new Date();
  const refDate = params.referenceDate || now;
  const expiresAt = new Date(now.getTime() + PDF_RETENTION_DAYS * 24 * 60 * 60 * 1000);

  let storageKey: string | null = null;
  let storageUrl: string | null = null;

  // Upload opcional para Backblaze B2 S3 (quando configurado em produção), mantendo cópia base64 no banco para resiliência total
  const hasB2 =
    !isExternalServicesDisabled() &&
    Boolean(process.env.B2_KEY_ID && process.env.B2_APPLICATION_KEY && process.env.B2_BUCKET_NAME);
  if (hasB2) {
    try {
      const bucket = process.env.B2_BUCKET_NAME || 'selectphoto-comprovantes-app';
      const safeType = params.documentType.toLowerCase();
      storageKey = `financial-pdfs/${params.companyId}/${safeType}/${crypto.randomUUID()}.pdf`;
      await uploadBufferViaPresignedUrl(s3, bucket, storageKey, pdfBuffer, 'application/pdf');
      const endpoint = (process.env.B2_ENDPOINT || 'https://s3.us-east-005.backblazeb2.com').replace(/\/$/, '');
      storageUrl = `${endpoint}/${bucket}/${storageKey}`;
    } catch (uploadErr) {
      console.warn('[PDF Archive] Falha não-bloqueante no upload B2; PDF preservado no PostgreSQL:', uploadErr);
      storageKey = null;
      storageUrl = null;
    }
  }

  const db = params.tx || prisma;
  const record = await db.storedFinancialPdf.create({
    data: {
      companyId: params.companyId,
      userId: params.userId || null,
      documentType: params.documentType,
      referenceId: params.referenceId || null,
      title: params.title.slice(0, 220),
      employeeName: params.employeeName.slice(0, 140),
      referenceDate: refDate,
      amountCents: params.amountCents ?? null,
      storageKey,
      storageUrl,
      pdfBase64: pdfBuffer.toString('base64'),
      metadata: (params.metadata || null) as Prisma.InputJsonValue,
      sha256,
      sizeBytes,
      createdById: params.createdById || null,
      expiresAt,
    },
  });

  return record;
}

export async function listStoredFinancialPdfs(params: {
  companyId: string;
  userId?: string | null;
  documentType?: string | null;
  startDate?: Date | null;
  endDate?: Date | null;
  limit?: number;
}) {
  const now = new Date();
  const limit = Math.max(1, Math.min(200, params.limit || 100));

  const where: Prisma.StoredFinancialPdfWhereInput = {
    companyId: params.companyId,
    expiresAt: { gt: now },
    ...(params.userId ? { userId: params.userId } : {}),
    ...(params.documentType ? { documentType: params.documentType } : {}),
    ...(params.startDate || params.endDate
      ? {
          referenceDate: {
            ...(params.startDate ? { gte: params.startDate } : {}),
            ...(params.endDate ? { lte: params.endDate } : {}),
          },
        }
      : {}),
  };

  const items = await prisma.storedFinancialPdf.findMany({
    where,
    select: {
      id: true,
      companyId: true,
      userId: true,
      documentType: true,
      referenceId: true,
      title: true,
      employeeName: true,
      referenceDate: true,
      amountCents: true,
      sha256: true,
      sizeBytes: true,
      createdAt: true,
      expiresAt: true,
      metadata: true,
    },
    orderBy: [{ referenceDate: 'desc' }, { createdAt: 'desc' }],
    take: limit,
  });

  return items.map((item) => {
    const remainingDays = Math.max(
      0,
      Math.ceil((item.expiresAt.getTime() - now.getTime()) / (24 * 60 * 60 * 1000))
    );
    return {
      ...item,
      retentionDaysRemaining: remainingDays,
    };
  });
}

export async function getStoredFinancialPdfBinary(params: {
  companyId: string;
  pdfId: string;
  requesterUserId: string;
  requesterRole: string;
}) {
  const adminRoles = ['ADMIN', 'COMPANY_ADMIN', 'SUPERVISOR', 'SUPER_ADMIN', 'OWNER'];
  const isAdmin = adminRoles.includes(String(params.requesterRole || '').toUpperCase());

  const doc = await prisma.storedFinancialPdf.findFirst({
    where: {
      id: params.pdfId,
      companyId: params.companyId,
    },
  });
  if (!doc) {
    throw Object.assign(new Error('Documento PDF não encontrado.'), { status: 404 });
  }
  if (!isAdmin && doc.userId !== params.requesterUserId) {
    throw Object.assign(new Error('Acesso negado: este documento pertence a outro funcionário.'), {
      status: 403,
    });
  }
  if (doc.expiresAt.getTime() <= Date.now()) {
    throw Object.assign(
      new Error('Documento expirado após o prazo de retenção de 365 dias.'),
      { status: 410 }
    );
  }
  if (!doc.pdfBase64) {
    throw Object.assign(new Error('Conteúdo binário do PDF indisponível.'), { status: 404 });
  }
  return {
    doc,
    buffer: Buffer.from(doc.pdfBase64, 'base64'),
  };
}

/**
 * Job de autoexclusão após 365 dias: remove o objeto .pdf do Backblaze B2 (quando houver)
 * e apaga os registros expirados de StoredFinancialPdf.
 */
export async function purgeExpiredFinancialPdfs(
  referenceNow: Date = new Date(),
  options?: {
    deleteB2Object?: (bucket: string, key: string) => Promise<void>;
  }
) {
  const expired = await prisma.storedFinancialPdf.findMany({
    where: {
      expiresAt: { lte: referenceNow },
    },
    select: {
      id: true,
      companyId: true,
      documentType: true,
      storageKey: true,
      title: true,
    },
    take: 500,
  });

  let s3DeletedCount = 0;
  let failedB2Count = 0;
  const deletableRows: typeof expired = [];
  const bucket = process.env.B2_BUCKET_NAME || 'selectphoto-comprovantes-app';
  const hasB2 =
    Boolean(options?.deleteB2Object) ||
    (!isExternalServicesDisabled() &&
      Boolean(process.env.B2_KEY_ID && process.env.B2_APPLICATION_KEY));

  const performDeleteB2 =
    options?.deleteB2Object ||
    (async (targetBucket: string, targetKey: string) => {
      await s3.send(
        new DeleteObjectCommand({
          Bucket: targetBucket,
          Key: targetKey,
        })
      );
    });

  for (const row of expired) {
    if (row.storageKey && hasB2) {
      try {
        await performDeleteB2(bucket, row.storageKey);
        s3DeletedCount += 1;
        deletableRows.push(row);
      } catch (err) {
        failedB2Count += 1;
        console.warn(
          `[CRON PDF 365d] Falha ao remover ${row.storageKey} do B2; registro ${row.id} preservado no banco para retry:`,
          err
        );
      }
    } else {
      deletableRows.push(row);
    }
  }

  if (deletableRows.length > 0) {
    await prisma.storedFinancialPdf.deleteMany({
      where: { id: { in: deletableRows.map((e) => e.id) } },
    });

    const byCompany = new Map<string, number>();
    for (const e of deletableRows) {
      byCompany.set(e.companyId, (byCompany.get(e.companyId) || 0) + 1);
    }
    for (const [compId, count] of byCompany.entries()) {
      await recordOperationalAuditEvent({
        companyId: compId,
        category: 'GOVERNANCE',
        action: 'FINANCIAL_PDFS_AUTO_PURGED_365D',
        entityType: 'StoredFinancialPdf',
        entityReference: `PDF_PURGE_${referenceNow.toISOString().slice(0, 10)}`,
        newValues: {
          deletedCount: count,
          failedB2Count,
          retentionDays: PDF_RETENTION_DAYS,
        },
        reason: `Autoexclusão programada de ${count} PDF(s) após retenção de ${PDF_RETENTION_DAYS} dias`,
        authorName: 'Sistema (Cron Retenção 365d)',
        authorRole: 'SYSTEM',
      }).catch(() => {});
    }
  }

  return {
    deletedCount: deletableRows.length,
    s3DeletedCount,
    failedB2Count,
  };
}
