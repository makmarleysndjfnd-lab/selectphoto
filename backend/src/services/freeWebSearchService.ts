import { validateExternalUrl } from './vaultService';
import { isExternalServicesDisabled } from '../utils/externalServices';
import {
  EventSearchConfigValues,
  addDaysToDateIso,
  formatDateBrt,
} from './eventSearchConfigService';

export const REGIONAL_INSTITUTIONAL_DOMAINS = {
  municipalPortals: [
    'www.goiania.go.gov.br',
    'www.anapolis.go.gov.br',
    'www.rioverde.go.gov.br',
    'www.cuiaba.mt.gov.br',
    'www.rondonopolis.mt.gov.br',
    'www.sinop.mt.gov.br',
    'www.campogrande.ms.gov.br',
    'www.dourados.ms.gov.br',
    'www.prefeitura.sp.gov.br',
    'prefeitura.pbh.gov.br',
    'www.curitiba.pr.gov.br',
    'www.uberlandia.mg.gov.br',
    'www.palmas.to.gov.br',
    'www.portoalegre.rs.gov.br',
    'www.florianopolis.sc.gov.br',
    'www.salvador.ba.gov.br',
    'www.fortaleza.ce.gov.br',
    'www.recife.pe.gov.br',
  ],
  officialGazettes: [
    'www.in.gov.br',
    'in.gov.br',
    'www.diariomunicipal.com.br',
    'diariomunicipal.com.br',
    'diariomunicipal.org',
    'diariooficial.go.gov.br',
    'agenciagoias.go.gov.br',
    'www.agm.go.gov.br',
    'www.iomat.mt.gov.br',
    'diariooficial.ms.gov.br',
    'www.spdo.ms.gov.br',
    'www.imprensaoficial.sp.gov.br',
    'www.doe.sp.gov.br',
    'www.iof.mg.gov.br',
    'www.aen.pr.gov.br',
    'www.diariooficial.ba.gov.br',
    'amm.org.br',
  ],
  ruralSyndicates: [
    'cnabrasil.org.br',
    'www.cnabrasil.org.br',
    'senar.org.br',
    'www.senar.org.br',
    'sistemafaeg.org.br',
    'faeg.org.br',
    'sistemafaeg.com.br',
    'sistemafamato.org.br',
    'famato.org.br',
    'portal.sistemafamasul.com.br',
    'sistemafamasul.com.br',
    'sistemafaep.org.br',
    'faemg.org.br',
    'sistemafaemg.org.br',
    'farsul.org.br',
    'faesp.org.br',
    'faesc.com.br',
    'faet.org.br',
    'sindicatorural.com.br',
  ],
} as const;

export const ALLOWED_INSTITUTIONAL_SUFFIXES = [
  'gov.br',
  'leg.br',
  'diariomunicipal.com.br',
  'diariomunicipal.org',
  'cnabrasil.org.br',
  'senar.org.br',
  'sistemafaeg.org.br',
  'sistemafaeg.com.br',
  'faeg.org.br',
  'sistemafamato.org.br',
  'famato.org.br',
  'sistemafamasul.com.br',
  'sistemafaep.org.br',
  'sistemafaemg.org.br',
  'faemg.org.br',
  'farsul.org.br',
  'faesp.org.br',
  'faesc.com.br',
  'faet.org.br',
  'sindicatorural.com.br',
  'amm.org.br',
] as const;

export const ALLOWED_FREE_RSS_DOMAINS: readonly string[] = Array.from(
  new Set([
    'news.google.com',
    'www.bing.com',
    ...REGIONAL_INSTITUTIONAL_DOMAINS.municipalPortals,
    ...REGIONAL_INSTITUTIONAL_DOMAINS.officialGazettes,
    ...REGIONAL_INSTITUTIONAL_DOMAINS.ruralSyndicates,
  ])
);

export const DEFAULT_RSS_TIMEOUT_MS = 8000;
export const DEFAULT_MAX_RSS_PAST_DAYS = 365;
export const DEFAULT_MAX_RSS_FUTURE_DAYS = 7;

export type FreeRssProviderName =
  | 'GOOGLE_NEWS_RSS'
  | 'BING_NEWS_RSS'
  | 'REGIONAL_INSTITUTIONAL_RSS';

export type InstitutionalSourceCategory =
  | 'MUNICIPAL_PORTAL'
  | 'OFFICIAL_GAZETTE'
  | 'RURAL_SYNDICATE'
  | 'NEWS_AGGREGATOR';

export interface FreeWebNewsItem {
  title: string;
  link: string;
  snippet: string;
  source: string;
  publishedAt: string | null;
  publishedDateBrt?: string | null;
  sourceCategory?: InstitutionalSourceCategory;
  feedProvider: FreeRssProviderName;
}

export interface FreeWebSearchOutput {
  items: FreeWebNewsItem[];
  queries: string[];
  feedsSucceeded: number;
  feedsFailed: number;
  feedErrors: string[];
  usedMockFixture: boolean;
  rawItemsCollected: number;
}

export interface ParseRssOptions {
  referenceDate?: Date;
  maxPastDays?: number | null;
  maxFutureDays?: number | null;
  rejectInvalidDates?: boolean;
}

export type FreeWebFeedFetcher = (params: {
  provider: FreeRssProviderName;
  url: string;
  query: string;
  timeoutMs: number;
}) => Promise<string>;

let freeWebFetcherOverride: FreeWebFeedFetcher | null = null;

export function setFreeWebSearchFetcherForTests(fetcher: FreeWebFeedFetcher | null): void {
  freeWebFetcherOverride = fetcher;
}

export function hasFreeWebSearchOverrideForTests(): boolean {
  return Boolean(freeWebFetcherOverride);
}

export async function validateRegionalRssUrl(
  rawUrl: string
): Promise<{ valid: boolean; error?: string; url?: URL }> {
  return validateExternalUrl(rawUrl, ALLOWED_FREE_RSS_DOMAINS, {
    allowedSuffixes: ALLOWED_INSTITUTIONAL_SUFFIXES,
  });
}

function decodeXmlEntities(raw: string): string {
  return String(raw || '')
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/&nbsp;/gi, ' ')
    .replace(/&#(\d+);/g, (_, code) => {
      const n = Number(code);
      return Number.isFinite(n) ? String.fromCharCode(n) : '';
    });
}

function stripHtmlTags(raw: string): string {
  return decodeXmlEntities(raw)
    .replace(/<[^>]*>/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function extractXmlTag(block: string, tagName: string): string {
  const escaped = tagName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(`<${escaped}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${escaped}>`, 'i');
  const m = re.exec(block);
  return m ? m[1].trim() : '';
}

function extractAtomOrRssLink(block: string): string {
  const direct = extractXmlTag(block, 'link');
  if (direct) return direct;
  const hrefMatch = /<link\b[^>]*\bhref=["']([^"']+)["'][^>]*\/?>/i.exec(block);
  return hrefMatch ? hrefMatch[1].trim() : '';
}

function sanitizeRssLink(rawLink: string): string {
  const cleaned = decodeXmlEntities(rawLink).trim();
  if (!/^https?:\/\//i.test(cleaned)) return '';
  if (/example\.com|exemplo\.com|localhost|127\.0\.0\.1/i.test(cleaned)) return '';
  return cleaned;
}

const TRACKING_QUERY_PARAMS = new Set([
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_term',
  'utm_content',
  'utm_id',
  'fbclid',
  'gclid',
  'yclid',
  'mc_cid',
  'mc_eid',
  'ocid',
  'cmpid',
  'ref',
  'ref_src',
]);

export function normalizeUrlDedupeKey(rawUrl: string): string {
  try {
    let u = new URL(rawUrl.trim());
    const wrappedTarget =
      u.searchParams.get('url') || u.searchParams.get('u') || u.searchParams.get('q');
    if (
      wrappedTarget &&
      /^https?:\/\//i.test(wrappedTarget) &&
      (u.hostname.includes('bing.com') || u.hostname.includes('google.'))
    ) {
      u = new URL(wrappedTarget);
    }

    const host = u.hostname.toLowerCase().replace(/^www\./, '');
    const pathClean = u.pathname.replace(/\/+$/, '');
    const cleanParams = new URLSearchParams();
    const keys = Array.from(u.searchParams.keys()).sort();
    for (const k of keys) {
      if (TRACKING_QUERY_PARAMS.has(k.toLowerCase())) continue;
      for (const v of u.searchParams.getAll(k)) {
        cleanParams.append(k, v);
      }
    }
    const qs = cleanParams.toString();
    return `${host}${pathClean}${qs ? `?${qs}` : ''}`;
  } catch {
    return rawUrl.toLowerCase().trim();
  }
}

export function normalizeTitleSlug(rawTitle: string): string {
  let base = String(rawTitle || '').trim();
  // Remove sufixo de veículo jornalístico no final ("Título do Evento - Portal X" ou "| Jornal Y")
  const outletSep = /^(.{15,}?)\s+(?:-|\||—|–)\s+[^-|—–]{2,50}$/.exec(base);
  if (outletSep) {
    base = outletSep[1];
  }
  return base
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export function classifyInstitutionalSource(
  rawUrl: string,
  sourceName?: string
): InstitutionalSourceCategory {
  let host = '';
  try {
    host = new URL(rawUrl).hostname.toLowerCase();
  } catch {
    host = '';
  }
  const srcLower = String(sourceName || '').toLowerCase();

  if (
    REGIONAL_INSTITUTIONAL_DOMAINS.ruralSyndicates.some(
      (d) => host === d || host.endsWith(`.${d}`)
    ) ||
    /sindicato\s+rural|faeg|famato|famasul|faemg|faep|faesp|faesc|farsul|senar|cnabrasil/i.test(
      `${host} ${srcLower}`
    )
  ) {
    return 'RURAL_SYNDICATE';
  }

  if (
    REGIONAL_INSTITUTIONAL_DOMAINS.officialGazettes.some(
      (d) => host === d || host.endsWith(`.${d}`)
    ) ||
    /di[aá]rio\s*oficial|imprensa\s*oficial|diariomunicipal|iomat|iof\.mg|in\.gov\.br/i.test(
      `${host} ${srcLower}`
    )
  ) {
    return 'OFFICIAL_GAZETTE';
  }

  if (
    REGIONAL_INSTITUTIONAL_DOMAINS.municipalPortals.some(
      (d) => host === d || host.endsWith(`.${d}`)
    ) ||
    host.endsWith('.gov.br') ||
    host.endsWith('.leg.br') ||
    /prefeitura|c[aâ]mara\s+municipal|portal\s+da\s+prefeitura/i.test(`${host} ${srcLower}`)
  ) {
    return 'MUNICIPAL_PORTAL';
  }

  return 'NEWS_AGGREGATOR';
}

function isValidCalendarYmd(year: number, month: number, day: number): boolean {
  if (!Number.isInteger(year) || !Number.isInteger(month) || !Number.isInteger(day)) {
    return false;
  }
  if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
    return false;
  }
  const probe = new Date(Date.UTC(year, month - 1, day, 12, 0, 0));
  return (
    probe.getUTCFullYear() === year &&
    probe.getUTCMonth() + 1 === month &&
    probe.getUTCDate() === day
  );
}

function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

export function formatTimestampBrtIso(date: Date): {
  isoBrt: string;
  dateBrt: string;
} {
  const shifted = new Date(date.getTime() - 3 * 3600 * 1000);
  const y = shifted.getUTCFullYear();
  const m = pad2(shifted.getUTCMonth() + 1);
  const d = pad2(shifted.getUTCDate());
  const hh = pad2(shifted.getUTCHours());
  const mm = pad2(shifted.getUTCMinutes());
  const ss = pad2(shifted.getUTCSeconds());
  return {
    dateBrt: `${y}-${m}-${d}`,
    isoBrt: `${y}-${m}-${d}T${hh}:${mm}:${ss}-03:00`,
  };
}

const RFC_MONTHS: Record<string, number> = {
  jan: 1,
  feb: 2,
  mar: 3,
  apr: 4,
  may: 5,
  jun: 6,
  jul: 7,
  aug: 8,
  sep: 9,
  oct: 10,
  nov: 11,
  dec: 12,
};

export function validateAndNormalizeRssDateBrt(
  rawDate: string,
  options?: {
    referenceDate?: Date;
    maxPastDays?: number | null;
    maxFutureDays?: number | null;
  }
): {
  valid: boolean;
  isoBrt: string | null;
  dateBrt: string | null;
  reason?: string;
} {
  const cleaned = String(rawDate || '').trim();
  if (!cleaned) {
    return { valid: true, isoBrt: null, dateBrt: null };
  }

  let parsedDate: Date | null = null;

  // 1. Formato brasileiro DD/MM/YYYY [HH:mm[:ss]] -> assumido no fuso -03:00
  const brMatch =
    /^(\d{2})\/(\d{2})\/(\d{4})(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?$/.exec(cleaned);
  if (brMatch) {
    const day = Number(brMatch[1]);
    const month = Number(brMatch[2]);
    const year = Number(brMatch[3]);
    const hh = Number(brMatch[4] ?? 12);
    const mm = Number(brMatch[5] ?? 0);
    const ss = Number(brMatch[6] ?? 0);
    if (
      !isValidCalendarYmd(year, month, day) ||
      hh > 23 ||
      mm > 59 ||
      ss > 59
    ) {
      return { valid: false, isoBrt: null, dateBrt: null, reason: 'INVALID_BR_CALENDAR_DATE' };
    }
    parsedDate = new Date(Date.UTC(year, month - 1, day, hh + 3, mm, ss));
  }

  // 2. Formato ISO YYYY-MM-DD[T| HH:mm[:ss][.sss][Z|±HH:MM]]
  if (!parsedDate) {
    const isoMatch =
      /^(\d{4})-(\d{2})-(\d{2})(?:[T\s](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$/i.exec(
        cleaned
      );
    if (isoMatch) {
      const year = Number(isoMatch[1]);
      const month = Number(isoMatch[2]);
      const day = Number(isoMatch[3]);
      const hh = Number(isoMatch[4] ?? 12);
      const mm = Number(isoMatch[5] ?? 0);
      const ss = Number(isoMatch[6] ?? 0);
      const tz = isoMatch[7];

      if (
        !isValidCalendarYmd(year, month, day) ||
        hh > 23 ||
        mm > 59 ||
        ss > 59
      ) {
        return { valid: false, isoBrt: null, dateBrt: null, reason: 'INVALID_ISO_CALENDAR_DATE' };
      }

      if (tz) {
        const normalizedTz = /^[+-]\d{4}$/.test(tz)
          ? `${tz.slice(0, 3)}:${tz.slice(3)}`
          : tz;
        const candidate = new Date(
          `${year}-${pad2(month)}-${pad2(day)}T${pad2(hh)}:${pad2(mm)}:${pad2(ss)}${normalizedTz}`
        );
        if (Number.isNaN(candidate.getTime())) {
          return { valid: false, isoBrt: null, dateBrt: null, reason: 'INVALID_ISO_TIMEZONE' };
        }
        parsedDate = candidate;
      } else {
        // Sem timezone explícito -> interpreta diretamente em Brasília (-03:00)
        parsedDate = new Date(Date.UTC(year, month - 1, day, hh + 3, mm, ss));
      }
    }
  }

  // 3. RFC-2822 RSS padrão (ex: "Tue, 10 Nov 2026 12:00:00 GMT" ou "-0300")
  if (!parsedDate) {
    const rfcMatch =
      /^(?:[A-Za-z]{3},\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})(?:\s+(\d{2}):(\d{2})(?::(\d{2}))?)?(?:\s+([A-Za-z]{1,5}|[+-]\d{4}))?$/i.exec(
        cleaned
      );
    if (rfcMatch) {
      const day = Number(rfcMatch[1]);
      const month = RFC_MONTHS[rfcMatch[2].toLowerCase()];
      const year = Number(rfcMatch[3]);
      const hh = Number(rfcMatch[4] ?? 12);
      const mm = Number(rfcMatch[5] ?? 0);
      const ss = Number(rfcMatch[6] ?? 0);
      const tzToken = rfcMatch[7];
      if (
        !month ||
        !isValidCalendarYmd(year, month, day) ||
        hh > 23 ||
        mm > 59 ||
        ss > 59
      ) {
        return { valid: false, isoBrt: null, dateBrt: null, reason: 'INVALID_RFC_CALENDAR_DATE' };
      }
      if (!tzToken) {
        parsedDate = new Date(Date.UTC(year, month - 1, day, hh + 3, mm, ss));
      } else {
        const probe = new Date(cleaned);
        if (Number.isNaN(probe.getTime())) {
          return { valid: false, isoBrt: null, dateBrt: null, reason: 'UNPARSEABLE_RFC_DATE' };
        }
        parsedDate = probe;
      }
    }
  }

  if (!parsedDate || Number.isNaN(parsedDate.getTime())) {
    return { valid: false, isoBrt: null, dateBrt: null, reason: 'UNRECOGNIZED_DATE_FORMAT' };
  }

  const formatted = formatTimestampBrtIso(parsedDate);
  const refDate = options?.referenceDate || new Date();
  const todayBrt = formatDateBrt(refDate);

  if (options?.maxPastDays !== null && options?.maxPastDays !== undefined) {
    const minDateBrt = addDaysToDateIso(todayBrt, -Math.max(1, options.maxPastDays));
    if (formatted.dateBrt < minDateBrt) {
      return { valid: false, isoBrt: null, dateBrt: null, reason: 'EXPIRED_BEFORE_BRT_WINDOW' };
    }
  }

  if (options?.maxFutureDays !== null && options?.maxFutureDays !== undefined) {
    const maxDateBrt = addDaysToDateIso(todayBrt, Math.max(0, options.maxFutureDays));
    if (formatted.dateBrt > maxDateBrt) {
      return { valid: false, isoBrt: null, dateBrt: null, reason: 'FUTURE_BEYOND_BRT_WINDOW' };
    }
  }

  return {
    valid: true,
    isoBrt: formatted.isoBrt,
    dateBrt: formatted.dateBrt,
  };
}

export function parseRssXmlItems(
  xmlText: string,
  feedProvider: FreeRssProviderName,
  options?: ParseRssOptions
): FreeWebNewsItem[] {
  const rawXml = String(xmlText || '');
  if (!rawXml || (!/<item[\s>]/i.test(rawXml) && !/<entry[\s>]/i.test(rawXml))) {
    return [];
  }

  const maxPastDays =
    options?.maxPastDays === undefined ? DEFAULT_MAX_RSS_PAST_DAYS : options.maxPastDays;
  const maxFutureDays =
    options?.maxFutureDays === undefined ? DEFAULT_MAX_RSS_FUTURE_DAYS : options.maxFutureDays;
  const rejectInvalidDates = options?.rejectInvalidDates !== false;
  const referenceDate = options?.referenceDate || new Date();

  const items: FreeWebNewsItem[] = [];
  const seenUrls = new Set<string>();
  const seenTitles = new Set<string>();

  const itemRegex = /<(?:item|entry)\b[^>]*>([\s\S]*?)<\/(?:item|entry)>/gi;
  let match: RegExpExecArray | null;

  while ((match = itemRegex.exec(rawXml)) !== null) {
    const block = match[1];
    const title = stripHtmlTags(extractXmlTag(block, 'title')).slice(0, 220);
    const linkRaw = extractAtomOrRssLink(block);
    const link = sanitizeRssLink(linkRaw);
    if (!title || !link) continue;

    // Deduplicação rigorosa já no parser XML (URL canônica + título normalizado sem veículo)
    const urlKey = normalizeUrlDedupeKey(link);
    const titleKey = normalizeTitleSlug(title);
    if (!urlKey || !titleKey) continue;
    if (seenUrls.has(urlKey) || seenTitles.has(titleKey)) continue;

    const pubDateRaw = stripHtmlTags(
      extractXmlTag(block, 'pubDate') ||
        extractXmlTag(block, 'dc:date') ||
        extractXmlTag(block, 'published') ||
        extractXmlTag(block, 'updated')
    );

    const dateCheck = validateAndNormalizeRssDateBrt(pubDateRaw, {
      referenceDate,
      maxPastDays,
      maxFutureDays,
    });
    if (!dateCheck.valid && rejectInvalidDates) {
      continue;
    }

    const descriptionRaw =
      extractXmlTag(block, 'description') ||
      extractXmlTag(block, 'summary') ||
      extractXmlTag(block, 'content');
    const snippet = stripHtmlTags(descriptionRaw).slice(0, 360);
    const sourceTag = stripHtmlTags(extractXmlTag(block, 'source')).slice(0, 100);
    const sourceCategory = classifyInstitutionalSource(link, sourceTag);

    const fallbackSource =
      feedProvider === 'GOOGLE_NEWS_RSS'
        ? 'Google News'
        : feedProvider === 'BING_NEWS_RSS'
          ? 'Bing News'
          : 'Portal Institucional Regional';

    seenUrls.add(urlKey);
    seenTitles.add(titleKey);

    items.push({
      title,
      link,
      snippet: snippet || title,
      source: sourceTag || fallbackSource,
      publishedAt: dateCheck.isoBrt,
      publishedDateBrt: dateCheck.dateBrt,
      sourceCategory,
      feedProvider,
    });
  }

  return items;
}

const STATE_NAMES_PT: Record<string, string> = {
  AC: 'Acre',
  AL: 'Alagoas',
  AM: 'Amazonas',
  AP: 'Amapá',
  BA: 'Bahia',
  CE: 'Ceará',
  DF: 'Distrito Federal',
  ES: 'Espírito Santo',
  GO: 'Goiás',
  MA: 'Maranhão',
  MG: 'Minas Gerais',
  MS: 'Mato Grosso do Sul',
  MT: 'Mato Grosso',
  PA: 'Pará',
  PB: 'Paraíba',
  PE: 'Pernambuco',
  PI: 'Piauí',
  PR: 'Paraná',
  RJ: 'Rio de Janeiro',
  RN: 'Rio Grande do Norte',
  RO: 'Rondônia',
  RR: 'Roraima',
  RS: 'Rio Grande do Sul',
  SC: 'Santa Catarina',
  SE: 'Sergipe',
  SP: 'São Paulo',
  TO: 'Tocantins',
};

export const STATE_HUB_CITIES_BY_UF: Record<string, readonly string[]> = {
  AC: ['Rio Branco', 'Cruzeiro do Sul'],
  AL: ['Maceió', 'Arapiraca'],
  AM: ['Manaus', 'Parintins'],
  AP: ['Macapá', 'Santana'],
  BA: ['Salvador', 'Feira de Santana', 'Vitória da Conquista', 'Luís Eduardo Magalhães'],
  CE: ['Fortaleza', 'Juazeiro do Norte', 'Sobral'],
  DF: ['Brasília', 'Taguatinga'],
  ES: ['Vitória', 'Vila Velha', 'Linhares'],
  GO: ['Goiânia', 'Anápolis', 'Rio Verde', 'Aparecida de Goiânia'],
  MA: ['São Luís', 'Imperatriz'],
  MG: ['Belo Horizonte', 'Uberlândia', 'Uberaba', 'Montes Claros'],
  MS: ['Campo Grande', 'Dourados', 'Três Lagoas'],
  MT: ['Cuiabá', 'Sinop', 'Rondonópolis', 'Sorriso'],
  PA: ['Belém', 'Santarém', 'Marabá'],
  PB: ['João Pessoa', 'Campina Grande'],
  PE: ['Recife', 'Caruaru', 'Petrolina'],
  PI: ['Teresina', 'Parnaíba'],
  PR: ['Curitiba', 'Londrina', 'Maringá', 'Cascavel'],
  RJ: ['Rio de Janeiro', 'Niterói', 'Campos dos Goytacazes'],
  RN: ['Natal', 'Mossoró'],
  RO: ['Porto Velho', 'Ji-Paraná', 'Ariquemes'],
  RR: ['Boa Vista', 'Rorainópolis'],
  RS: ['Porto Alegre', 'Caxias do Sul', 'Passo Fundo'],
  SC: ['Florianópolis', 'Joinville', 'Chapecó', 'Blumenau'],
  SE: ['Aracaju', 'Itabaiana'],
  SP: ['São Paulo', 'Campinas', 'Ribeirão Preto', 'Barretos', 'Sorocaba'],
  TO: ['Palmas', 'Araguaína', 'Gurupi'],
};

const REGIONAL_SOURCE_HINTS_BY_UF: Record<
  string,
  { govSuffix: string; ruralDomain: string }
> = {
  GO: { govSuffix: 'go.gov.br', ruralDomain: 'sistemafaeg.org.br' },
  MT: { govSuffix: 'mt.gov.br', ruralDomain: 'sistemafamato.org.br' },
  MS: { govSuffix: 'ms.gov.br', ruralDomain: 'sistemafamasul.com.br' },
  MG: { govSuffix: 'mg.gov.br', ruralDomain: 'faemg.org.br' },
  SP: { govSuffix: 'sp.gov.br', ruralDomain: 'faesp.org.br' },
  PR: { govSuffix: 'pr.gov.br', ruralDomain: 'sistemafaep.org.br' },
  SC: { govSuffix: 'sc.gov.br', ruralDomain: 'faesc.com.br' },
  RS: { govSuffix: 'rs.gov.br', ruralDomain: 'farsul.org.br' },
  BA: { govSuffix: 'ba.gov.br', ruralDomain: 'cnabrasil.org.br' },
  TO: { govSuffix: 'to.gov.br', ruralDomain: 'faet.org.br' },
  RR: { govSuffix: 'rr.gov.br', ruralDomain: 'cnabrasil.org.br' },
};

function inferStateUf(city?: string, stateUF?: string): string {
  const explicit = String(stateUF || '').trim().toUpperCase();
  if (/^[A-Z]{2}$/.test(explicit) && STATE_NAMES_PT[explicit]) {
    return explicit;
  }
  const cityRaw = String(city || '').trim();
  const ufMatch = /(?:^|[-/,\s])([A-Z]{2})$/.exec(cityRaw.toUpperCase());
  if (ufMatch && STATE_NAMES_PT[ufMatch[1]]) {
    return ufMatch[1];
  }
  return '';
}

export function buildFreeWebSearchQueries(params: {
  mode: 'CITY' | 'STATE_RADAR';
  city?: string;
  stateUF?: string;
  config: EventSearchConfigValues;
  referenceDate?: Date;
}): string[] {
  const { mode, city, stateUF, config, referenceDate = new Date() } = params;
  const todayBrt = formatDateBrt(referenceDate);
  const horizonDays = Math.max(1, Number(config?.horizonDays || 90));
  const windowEndBrt = addDaysToDateIso(todayBrt, horizonDays);
  const currentYear = Number(todayBrt.slice(0, 4)) || new Date().getFullYear();
  const currentMonth = Number(todayBrt.slice(5, 7)) || 1;
  const endYear = Number(windowEndBrt.slice(0, 4)) || currentYear;

  const targetYearsSet = new Set<number>([currentYear]);
  for (let y = currentYear; y <= endYear; y++) {
    targetYearsSet.add(y);
  }
  if (currentMonth >= 9 && targetYearsSet.size === 1) {
    targetYearsSet.add(currentYear + 1);
  }
  const targetYears = Array.from(targetYearsSet).sort((a, b) => a - b);
  const yearClause = targetYears.length > 1 ? targetYears.join(' OR ') : `${currentYear}`;

  const cleanCity = String(city || '').replace(/"/g, '').trim();
  const resolvedUf = inferStateUf(cleanCity, stateUF);
  const stateName = STATE_NAMES_PT[resolvedUf] || resolvedUf;
  const cityNameOnly = cleanCity.replace(/\s*[-/,]\s*[A-Za-z]{2}$/, '').trim() || cleanCity;
  const hubCities = resolvedUf ? (STATE_HUB_CITIES_BY_UF[resolvedUf] || []) : [];

  const targetTerm =
    mode === 'CITY'
      ? resolvedUf
        ? `"${cityNameOnly}" ${resolvedUf}`
        : `"${cityNameOnly}"`
      : resolvedUf
        ? `("${stateName}" OR ${resolvedUf})`
        : `"${stateName}"`;

  const enabledTypes = Array.isArray(config.eventTypes)
    ? config.eventTypes.filter((t) => t.enabled !== false).map((t) => t.name.trim())
    : [];

  const nextYearTerms = Array.from(
    new Set([
      'calendário',
      'programação',
      '"agenda de eventos"',
      'exposição',
      'rodeio',
      'feira',
      'show',
      ...enabledTypes
        .slice(0, 3)
        .map((t) => `"${t.toLowerCase().replace(/"/g, '').trim()}"`),
    ])
  );

  const regionalHint = resolvedUf ? REGIONAL_SOURCE_HINTS_BY_UF[resolvedUf] : undefined;
  const govSiteOp = regionalHint ? `site:${regionalHint.govSuffix}` : 'site:gov.br';
  const ruralSiteOp =
    regionalHint && regionalHint.ruralDomain !== 'cnabrasil.org.br'
      ? `site:${regionalHint.ruralDomain}`
      : 'site:cnabrasil.org.br';

  if (mode === 'STATE_RADAR') {
    const hubClause =
      hubCities.length > 0
        ? `(${hubCities.map((c) => `"${c}"`).join(' OR ')})`
        : targetTerm;

    const qStateAgro = `${targetTerm} (rodeio OR "exposição agropecuária" OR cavalgada OR expoagro) (${yearClause})`;
    const qHubAgenda = `${hubClause} (exposição OR rodeio OR feira OR festival OR show OR "festa municipal") (${yearClause})`;
    const qStateCalendar = `${targetTerm} (calendário OR programação OR "agenda de eventos" OR formatura OR congresso OR circo OR "parque de diversões") (${yearClause})`;
    const qHubCalendar = `${hubClause} (calendário OR programação OR "agenda de eventos" OR formatura OR congresso) (${yearClause})`;
    const qStateTicketing = `("${stateName}" OR ${hubClause}) (Sympla OR "Bilheteria Digital" OR "Guichê Web" OR BaladaAPP OR Eventim OR Ingresse) (${yearClause})`;
    const qStateNextYear =
      targetYears.length > 1
        ? `("${stateName}" OR ${hubClause}) (${nextYearTerms.join(' OR ')}) ${targetYears[targetYears.length - 1]}`
        : null;
    const qGov = `${targetTerm} ${govSiteOp} (calendário OR programação OR "festa municipal" OR exposição OR feira) (${yearClause})`;
    const qRural = `${targetTerm} ${ruralSiteOp} (expoagro OR "exposição agropecuária" OR rodeio OR cavalgada OR feira) (${yearClause})`;

    return [
      qStateAgro,
      qHubAgenda,
      qStateCalendar,
      qHubCalendar,
      qStateTicketing,
      ...(qStateNextYear ? [qStateNextYear] : []),
      qGov,
      qRural,
    ];
  }

  // Consultas amplas de alta cobertura para cidade (sem operador site: restritivo)
  const q1 = `${targetTerm} (rodeio OR "exposição agropecuária" OR cavalgada OR expoagro) (${yearClause})`;
  const q2 = `${targetTerm} (feira OR "festa municipal" OR "aniversário da cidade" OR festival OR show) (${yearClause})`;

  const extraTerms: string[] = [
    'calendário',
    'programação',
    '"agenda de eventos"',
    'formatura',
    'congresso',
    'circo',
    '"parque de diversões"',
  ];
  for (const tRaw of enabledTypes) {
    const tLower = tRaw.toLowerCase();
    if (tLower.includes('circo') || tLower.includes('parque') || tLower.includes('show')) continue;
    const clean = tLower.replace(/[^a-z0-9çãéíóúâêôà\s]/gi, '').trim();
    if (clean && !extraTerms.includes(`"${clean}"`) && extraTerms.length < 9) {
      extraTerms.push(`"${clean}"`);
    }
  }
  const q3 = `${targetTerm} (${extraTerms.join(' OR ')}) (${yearClause})`;
  const qTicketing = `${targetTerm} (Sympla OR "Bilheteria Digital" OR "Guichê Web" OR BaladaAPP OR Eventim OR Ingresse) (${yearClause})`;

  const qNextYear =
    targetYears.length > 1
      ? `${targetTerm} (${nextYearTerms.join(' OR ')}) ${targetYears[targetYears.length - 1]}`
      : null;

  // Consultas institucionais separadas das amplas, com no máximo 1 operador site: por query
  const qGov = `${targetTerm} ${govSiteOp} (calendário OR programação OR "festa municipal" OR exposição OR feira) (${yearClause})`;
  const qRural = `${targetTerm} ${ruralSiteOp} (expoagro OR "exposição agropecuária" OR rodeio OR cavalgada OR feira) (${yearClause})`;

  return [
    q1,
    q2,
    q3,
    qTicketing,
    ...(qNextYear ? [qNextYear] : []),
    qGov,
    qRural,
  ];
}

async function fetchRssXmlWithSsrfGuard(params: {
  provider: FreeRssProviderName;
  url: string;
  query: string;
  timeoutMs: number;
}): Promise<string> {
  if (freeWebFetcherOverride) {
    return await freeWebFetcherOverride(params);
  }

  const check = await validateRegionalRssUrl(params.url);
  if (!check.valid) {
    throw new Error(check.error || `Domínio RSS não autorizado: ${params.url}`);
  }

  const res = await fetch(params.url, {
    method: 'GET',
    headers: {
      'User-Agent': 'Mozilla/5.0 (compatible; LumoraEventResearch/1.0; +https://lumora.app)',
      Accept: 'application/rss+xml, application/xml, text/xml;q=0.9, */*;q=0.5',
      'Accept-Language': 'pt-BR,pt;q=0.9',
    },
    signal: AbortSignal.timeout(params.timeoutMs),
  });

  if (!res.ok) {
    throw new Error(`${params.provider} retornou HTTP ${res.status}`);
  }

  return await res.text();
}

export async function searchEventsWebFree(params: {
  mode: 'CITY' | 'STATE_RADAR';
  city?: string;
  stateUF?: string;
  config: EventSearchConfigValues;
  referenceDate?: Date;
  timeoutMs?: number;
  maxItems?: number;
}): Promise<FreeWebSearchOutput> {
  const {
    mode,
    city,
    stateUF,
    config,
    referenceDate = new Date(),
    timeoutMs = DEFAULT_RSS_TIMEOUT_MS,
    maxItems = 75,
  } = params;

  const effectiveMaxFutureDays = Math.max(
    DEFAULT_MAX_RSS_FUTURE_DAYS,
    Number(config?.horizonDays || 0)
  );

  const queries = buildFreeWebSearchQueries({
    mode,
    city,
    stateUF,
    config,
    referenceDate,
  });

  if (isExternalServicesDisabled() && !freeWebFetcherOverride) {
    const todayIso = formatDateBrt(referenceDate);
    const label =
      mode === 'CITY'
        ? String(city || 'Rio Verde - GO').trim()
        : `${STATE_NAMES_PT[String(stateUF || 'GO').toUpperCase()] || stateUF || 'Goiás'}`;
    return {
      items: [
        {
          title: `Exposição Agropecuária e Rodeio de ${label} confirma programação oficial`,
          link: `https://news.google.com/rss/articles/fixture-${mode.toLowerCase()}-1`,
          snippet: `Programação oficial confirmada em ${label} com rodeio, praça de alimentação e shows para famílias.`,
          source: 'Portal Regional BR',
          publishedAt: `${todayIso}T12:00:00-03:00`,
          publishedDateBrt: todayIso,
          sourceCategory: 'NEWS_AGGREGATOR',
          feedProvider: 'GOOGLE_NEWS_RSS',
        },
        {
          title: `Festa Tradicional e Parque de Diversões em ${label}`,
          link: `https://www.bing.com/news/search?q=fixture-${mode.toLowerCase()}-2`,
          snippet: `Tradicional festa do município confirma 5 dias de evento aberto ao público em ${label}.`,
          source: 'Diário Municipal',
          publishedAt: `${todayIso}T12:00:00-03:00`,
          publishedDateBrt: todayIso,
          sourceCategory: 'OFFICIAL_GAZETTE',
          feedProvider: 'BING_NEWS_RSS',
        },
      ],
      queries,
      feedsSucceeded: 2,
      feedsFailed: 0,
      feedErrors: [],
      usedMockFixture: true,
      rawItemsCollected: 2,
    };
  }

  const tasks: Array<{
    provider: FreeRssProviderName;
    url: string;
    query: string;
  }> = [];

  for (const q of queries) {
    const encoded = encodeURIComponent(q);
    tasks.push({
      provider: 'GOOGLE_NEWS_RSS',
      url: `https://news.google.com/rss/search?q=${encoded}&hl=pt-BR&gl=BR&ceid=BR:pt-419`,
      query: q,
    });
    tasks.push({
      provider: 'BING_NEWS_RSS',
      url: `https://www.bing.com/news/search?q=${encoded}&format=rss&mkt=pt-BR`,
      query: q,
    });
  }

  const results = await Promise.allSettled(
    tasks.map(async (t) => {
      const xml = await fetchRssXmlWithSsrfGuard({
        provider: t.provider,
        url: t.url,
        query: t.query,
        timeoutMs,
      });
      return parseRssXmlItems(xml, t.provider, {
        referenceDate,
        maxPastDays: DEFAULT_MAX_RSS_PAST_DAYS,
        maxFutureDays: effectiveMaxFutureDays,
        rejectInvalidDates: true,
      });
    })
  );

  let feedsSucceeded = 0;
  let feedsFailed = 0;
  let rawItemsCollected = 0;
  const feedErrors: string[] = [];
  const perTaskItems: FreeWebNewsItem[][] = [];

  for (let i = 0; i < results.length; i++) {
    const res = results[i];
    if (res.status === 'fulfilled') {
      feedsSucceeded++;
      rawItemsCollected += res.value.length;
      if (res.value.length > 0) {
        perTaskItems.push(res.value);
      }
    } else {
      feedsFailed++;
      feedErrors.push(`${tasks[i].provider}: ${res.reason?.message || String(res.reason)}`);
    }
  }

  const seenUrls = new Set<string>();
  const seenTitles = new Set<string>();
  const deduped: FreeWebNewsItem[] = [];

  // Intercalamento round-robin entre consultas/provedores para que uma única query não monopolize o limite
  let maxBucketLen = 0;
  for (const bucket of perTaskItems) {
    if (bucket.length > maxBucketLen) maxBucketLen = bucket.length;
  }

  for (let idx = 0; idx < maxBucketLen && deduped.length < maxItems; idx++) {
    for (const bucket of perTaskItems) {
      if (idx >= bucket.length) continue;
      const item = bucket[idx];
      const urlKey = normalizeUrlDedupeKey(item.link);
      const titleKey = normalizeTitleSlug(item.title);
      if (!urlKey || !titleKey) continue;
      if (seenUrls.has(urlKey) || seenTitles.has(titleKey)) continue;
      seenUrls.add(urlKey);
      seenTitles.add(titleKey);
      deduped.push(item);
      if (deduped.length >= maxItems) break;
    }
  }

  return {
    items: deduped,
    queries,
    feedsSucceeded,
    feedsFailed,
    feedErrors,
    usedMockFixture: false,
    rawItemsCollected,
  };
}
