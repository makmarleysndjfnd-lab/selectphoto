import { validateExternalUrl } from './vaultService';
import { isExternalServicesDisabled } from '../utils/externalServices';
import {
  EventSearchConfigValues,
  formatDateBrt,
} from './eventSearchConfigService';

export const ALLOWED_FREE_RSS_DOMAINS = [
  'news.google.com',
  'www.bing.com',
] as const;

export const DEFAULT_RSS_TIMEOUT_MS = 8000;

export type FreeRssProviderName = 'GOOGLE_NEWS_RSS' | 'BING_NEWS_RSS';

export interface FreeWebNewsItem {
  title: string;
  link: string;
  snippet: string;
  source: string;
  publishedAt: string | null;
  feedProvider: FreeRssProviderName;
}

export interface FreeWebSearchOutput {
  items: FreeWebNewsItem[];
  queries: string[];
  feedsSucceeded: number;
  feedsFailed: number;
  feedErrors: string[];
  usedMockFixture: boolean;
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
  const re = new RegExp(`<${tagName}(?:\\s[^>]*)?>([\\s\\S]*?)<\\/${tagName}>`, 'i');
  const m = re.exec(block);
  return m ? m[1].trim() : '';
}

function sanitizeRssLink(rawLink: string): string {
  const cleaned = decodeXmlEntities(rawLink).trim();
  if (!/^https?:\/\//i.test(cleaned)) return '';
  if (/example\.com|exemplo\.com|localhost|127\.0\.0\.1/i.test(cleaned)) return '';
  return cleaned;
}

function normalizeUrlDedupeKey(rawUrl: string): string {
  try {
    const u = new URL(rawUrl);
    const host = u.hostname.toLowerCase().replace(/^www\./, '');
    const pathClean = u.pathname.replace(/\/+$/, '');
    return `${host}${pathClean}${u.search}`;
  } catch {
    return rawUrl.toLowerCase().trim();
  }
}

function normalizeTitleSlug(rawTitle: string): string {
  return String(rawTitle || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

export function parseRssXmlItems(
  xmlText: string,
  feedProvider: FreeRssProviderName
): FreeWebNewsItem[] {
  const rawXml = String(xmlText || '');
  if (!rawXml || !/<item[\s>]/i.test(rawXml)) return [];

  const items: FreeWebNewsItem[] = [];
  const itemRegex = /<item\b[^>]*>([\s\S]*?)<\/item>/gi;
  let match: RegExpExecArray | null;

  while ((match = itemRegex.exec(rawXml)) !== null) {
    const block = match[1];
    const title = stripHtmlTags(extractXmlTag(block, 'title')).slice(0, 220);
    const linkRaw = extractXmlTag(block, 'link');
    const link = sanitizeRssLink(linkRaw);
    if (!title || !link) continue;

    const descriptionRaw = extractXmlTag(block, 'description');
    const snippet = stripHtmlTags(descriptionRaw).slice(0, 360);
    const sourceTag = stripHtmlTags(extractXmlTag(block, 'source')).slice(0, 100);
    const pubDateRaw = stripHtmlTags(extractXmlTag(block, 'pubDate'));

    let publishedAt: string | null = null;
    if (pubDateRaw) {
      const parsedDate = new Date(pubDateRaw);
      if (!Number.isNaN(parsedDate.getTime())) {
        publishedAt = parsedDate.toISOString();
      }
    }

    const fallbackSource = feedProvider === 'GOOGLE_NEWS_RSS' ? 'Google News' : 'Bing News';
    items.push({
      title,
      link,
      snippet: snippet || title,
      source: sourceTag || fallbackSource,
      publishedAt,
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

export function buildFreeWebSearchQueries(params: {
  mode: 'CITY' | 'STATE_RADAR';
  city?: string;
  stateUF?: string;
  config: EventSearchConfigValues;
  referenceDate?: Date;
}): string[] {
  const { mode, city, stateUF, config, referenceDate = new Date() } = params;
  const todayBrt = formatDateBrt(referenceDate);
  const currentYear = Number(todayBrt.slice(0, 4)) || new Date().getFullYear();
  const currentMonth = Number(todayBrt.slice(5, 7)) || 1;
  const yearClause =
    currentMonth >= 9 ? `${currentYear} OR ${currentYear + 1}` : `${currentYear}`;

  const targetTerm =
    mode === 'CITY'
      ? `"${String(city || '').replace(/"/g, '').trim()}"`
      : `"${STATE_NAMES_PT[String(stateUF || '').toUpperCase()] || String(stateUF || '').toUpperCase()}"`;

  const enabledTypes = Array.isArray(config.eventTypes)
    ? config.eventTypes.filter((t) => t.enabled !== false).map((t) => t.name.toLowerCase())
    : [];

  const q1 = `${targetTerm} (rodeio OR "exposição agropecuária" OR cavalgada OR expoagro) (${yearClause})`;
  const q2 = `${targetTerm} (feira OR "festa municipal" OR "aniversário da cidade" OR festival OR show) (${yearClause})`;

  const extraTerms: string[] = ['circo', 'parque de diversões'];
  for (const tName of enabledTypes) {
    if (tName.includes('circo') || tName.includes('parque') || tName.includes('show')) continue;
    const clean = tName.replace(/[^a-z0-9çãéíóúâêôà\s]/gi, '').trim();
    if (clean && !extraTerms.includes(clean) && extraTerms.length < 4) {
      extraTerms.push(`"${clean}"`);
    }
  }
  const q3 = `${targetTerm} (${extraTerms.join(' OR ')}) (${yearClause})`;

  return [q1, q2, q3];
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

  const check = await validateExternalUrl(params.url, ALLOWED_FREE_RSS_DOMAINS);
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
    maxItems = 35,
  } = params;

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
          publishedAt: `${todayIso}T12:00:00.000Z`,
          feedProvider: 'GOOGLE_NEWS_RSS',
        },
        {
          title: `Festa Tradicional e Parque de Diversões em ${label}`,
          link: `https://www.bing.com/news/search?q=fixture-${mode.toLowerCase()}-2`,
          snippet: `Tradicional festa do município confirma 5 dias de evento aberto ao público em ${label}.`,
          source: 'Diário Municipal',
          publishedAt: `${todayIso}T12:00:00.000Z`,
          feedProvider: 'BING_NEWS_RSS',
        },
      ],
      queries,
      feedsSucceeded: 2,
      feedsFailed: 0,
      feedErrors: [],
      usedMockFixture: true,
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
      return parseRssXmlItems(xml, t.provider);
    })
  );

  let feedsSucceeded = 0;
  let feedsFailed = 0;
  const feedErrors: string[] = [];
  const rawItems: FreeWebNewsItem[] = [];

  for (let i = 0; i < results.length; i++) {
    const res = results[i];
    if (res.status === 'fulfilled') {
      feedsSucceeded++;
      rawItems.push(...res.value);
    } else {
      feedsFailed++;
      feedErrors.push(`${tasks[i].provider}: ${res.reason?.message || String(res.reason)}`);
    }
  }

  const seenUrls = new Set<string>();
  const seenTitles = new Set<string>();
  const deduped: FreeWebNewsItem[] = [];

  for (const item of rawItems) {
    const urlKey = normalizeUrlDedupeKey(item.link);
    const titleKey = normalizeTitleSlug(item.title);
    if (!urlKey || !titleKey) continue;
    if (seenUrls.has(urlKey) || seenTitles.has(titleKey)) continue;
    seenUrls.add(urlKey);
    seenTitles.add(titleKey);
    deduped.push(item);
    if (deduped.length >= maxItems) break;
  }

  return {
    items: deduped,
    queries,
    feedsSucceeded,
    feedsFailed,
    feedErrors,
    usedMockFixture: false,
  };
}
