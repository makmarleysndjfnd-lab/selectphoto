import { prisma } from './prisma';

export type CompanyPlanPreset =
  | 'FULL'
  | 'SOLO_SELLER'
  | 'SIMPLE_SALES'
  | 'MONTHLY_COMMISSION'
  | 'CUSTOM';

export type CompanyFeatureCategory =
  | 'ESTOQUE_FLUXO'
  | 'VENDAS_PAGAMENTOS'
  | 'GESTAO_EQUIPE_IA';

export const COMPANY_FEATURE_KEYS = [
  // Grupo A — Produção, Estoque e Logística de Fichas (9)
  'moduloFotografo',
  'rotasLotes',
  'estoqueVirgem',
  'rebolo',
  'estoqueCapas',
  'trocaBooks',
  'naoVenda',
  'conferenciaQrBase',
  'roteiroInteligente',

  // Grupo B — Vendas, Formas de Pagamento e Cobrança (11)
  'pagamentoDinheiro',
  'pagamentoPix',
  'pagamentoDebito',
  'pagamentoCredito',
  'pagamentoMisto',
  'crediario',
  'boletosAsaas',
  'renegociacao',
  'serasa',
  'conferenciaQrVenda',
  'estornoVendas',

  // Grupo C — Gestão, Equipe, Frota e Inteligência (12)
  'saudeEmpresa',
  'estatisticasBi',
  'fechamentoDiario',
  'comissoes',
  'valesPendencias',
  'funcionariosEquipes',
  'frotaVeiculos',
  'checklistFrota',
  'custosViagem',
  'agendaLembretes',
  'radarEventosIa',
  'prospectosRoi',
] as const;

export type CompanyFeatureKey = (typeof COMPANY_FEATURE_KEYS)[number];
export type CompanyFeatureFlags = Record<CompanyFeatureKey, boolean>;

export interface CompanyFeatureMetadata {
  key: CompanyFeatureKey;
  labelPtBr: string;
  descriptionPtBr: string;
  category: CompanyFeatureCategory;
  categoryLabelPtBr: string;
  requires: CompanyFeatureKey[];
  impliedDisabledBy: CompanyFeatureKey[];
}

export interface ResolvedCompanyFeatures {
  planPreset: CompanyPlanPreset;
  features: CompanyFeatureFlags;
  soloMode: boolean;
  enabledCount: number;
  totalCount: number;
}

export class CompanyFeaturesValidationError extends Error {
  status: number;
  code: string;
  details?: Record<string, unknown>;

  constructor(code: string, message: string, details?: Record<string, unknown>) {
    super(message);
    this.name = 'CompanyFeaturesValidationError';
    this.status = 400;
    this.code = code;
    this.details = details;
  }
}

export const CATEGORY_LABELS_PT_BR: Record<CompanyFeatureCategory, string> = {
  ESTOQUE_FLUXO: 'Produção, Estoque e Fluxo de Fichas',
  VENDAS_PAGAMENTOS: 'Vendas, Formas de Pagamento e Cobrança',
  GESTAO_EQUIPE_IA: 'Gestão, Equipe, Frota e Inteligência',
};

export const COMPANY_FEATURE_CATALOG: readonly CompanyFeatureMetadata[] = Object.freeze([
  // Grupo A (9)
  {
    key: 'moduloFotografo',
    labelPtBr: 'Módulo Fotógrafo',
    descriptionPtBr: 'Captura de fichas em campo pelos fotógrafos e abertura de sessões de lote.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['funcionariosEquipes', 'rotasLotes'],
    impliedDisabledBy: ['funcionariosEquipes', 'rotasLotes'],
  },
  {
    key: 'rotasLotes',
    labelPtBr: 'Rotas, Lotes e Chegada',
    descriptionPtBr: 'Gestão de lotes por cidade/evento, liberação da gráfica e chegada de rotas.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['funcionariosEquipes'],
    impliedDisabledBy: ['funcionariosEquipes'],
  },
  {
    key: 'estoqueVirgem',
    labelPtBr: 'Estoque Virgem (1º Ciclo)',
    descriptionPtBr: 'Distribuição e controle de books virgens do primeiro ciclo comercial.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['rotasLotes'],
    impliedDisabledBy: ['funcionariosEquipes', 'rotasLotes'],
  },
  {
    key: 'rebolo',
    labelPtBr: 'Rebolo (2º Ciclo)',
    descriptionPtBr: 'Repescagem, validade e redistribuição de fichas no ciclo de Rebolo.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['rotasLotes'],
    impliedDisabledBy: ['funcionariosEquipes', 'rotasLotes'],
  },
  {
    key: 'estoqueCapas',
    labelPtBr: 'Estoque de Capas',
    descriptionPtBr: 'Controle de estoque central de capas, transferências e baixa automática na venda.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'trocaBooks',
    labelPtBr: 'Troca / Repasse de Books',
    descriptionPtBr: 'Repasse de fichas entre vendedores em campo com confirmação.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['funcionariosEquipes', 'rotasLotes'],
    impliedDisabledBy: ['funcionariosEquipes', 'rotasLotes'],
  },
  {
    key: 'naoVenda',
    labelPtBr: 'Registro de Não-Venda',
    descriptionPtBr: 'Registro de recusa ou ausência do cliente com assinatura em tela cheia.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'conferenciaQrBase',
    labelPtBr: 'Conferência QR de Devolução na Base',
    descriptionPtBr: 'Leitura de QR Code pelo Admin no recebimento físico de books devolvidos.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: ['rotasLotes'],
    impliedDisabledBy: ['funcionariosEquipes', 'rotasLotes'],
  },
  {
    key: 'roteiroInteligente',
    labelPtBr: 'Roteiro Inteligente de Visitas',
    descriptionPtBr: 'Otimização de sequência de visitas e mapa geolocalizado das fichas.',
    category: 'ESTOQUE_FLUXO',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.ESTOQUE_FLUXO,
    requires: [],
    impliedDisabledBy: [],
  },

  // Grupo B (11)
  {
    key: 'pagamentoDinheiro',
    labelPtBr: 'Pagamento em Dinheiro',
    descriptionPtBr: 'Permite registrar vendas e entradas pagas em espécie.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'pagamentoPix',
    labelPtBr: 'Pagamento via Pix',
    descriptionPtBr: 'Permite vendas via Pix e exibição da chave Pix configurada pela empresa.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'pagamentoDebito',
    labelPtBr: 'Cartão de Débito',
    descriptionPtBr: 'Permite registrar vendas e entradas no cartão de débito.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'pagamentoCredito',
    labelPtBr: 'Cartão de Crédito',
    descriptionPtBr: 'Permite registrar vendas e entradas no cartão de crédito.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'pagamentoMisto',
    labelPtBr: 'Pagamento Misto',
    descriptionPtBr: 'Combina duas ou mais formas de pagamento na mesma venda (exige ao menos 2 métodos ativos).',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'crediario',
    labelPtBr: 'Crediário Próprio / Parcelamento',
    descriptionPtBr: 'Criação de contratos parcelados, controle de vencimentos e baixas de parcelas.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'boletosAsaas',
    labelPtBr: 'Boletos e Pix Bancário (Asaas)',
    descriptionPtBr: 'Emissão de boletos/carnês bancários e conciliação automática via webhook Asaas.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: ['crediario'],
    impliedDisabledBy: ['crediario'],
  },
  {
    key: 'renegociacao',
    labelPtBr: 'Renegociação de Dívidas',
    descriptionPtBr: 'Renegociação de contratos vencidos com juros, multa e recálculo de parcelas.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: ['crediario'],
    impliedDisabledBy: ['crediario'],
  },
  {
    key: 'serasa',
    labelPtBr: 'Negativação Serasa',
    descriptionPtBr: 'Envio e baixa de negativações Serasa via integração Asaas v3.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: ['crediario', 'boletosAsaas'],
    impliedDisabledBy: ['crediario', 'boletosAsaas'],
  },
  {
    key: 'conferenciaQrVenda',
    labelPtBr: 'Conferência QR Pós-Venda',
    descriptionPtBr: 'Link/QR público para o comprador conferir valores, recibo e avaliar atendimento.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'estornoVendas',
    labelPtBr: 'Estorno e Cancelamento de Vendas',
    descriptionPtBr: 'Estorno parcial, ajuste financeiro e cancelamento auditado de vendas.',
    category: 'VENDAS_PAGAMENTOS',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.VENDAS_PAGAMENTOS,
    requires: [],
    impliedDisabledBy: [],
  },

  // Grupo C (12)
  {
    key: 'saudeEmpresa',
    labelPtBr: 'Fluxo de Caixa e Saúde Financeira',
    descriptionPtBr: 'Painel executivo de caixa real, faturamento contratado e saúde financeira.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'estatisticasBi',
    labelPtBr: 'Estatísticas e Rankings (BI)',
    descriptionPtBr: 'Painéis de conversão, comparativos por cidade/lote e rankings de vendedores.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'fechamentoDiario',
    labelPtBr: 'Fechamento Diário e Repasse',
    descriptionPtBr: 'Acerto diário de dinheiro em mãos e fechamento de cidades por vendedor.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: ['funcionariosEquipes'],
    impliedDisabledBy: ['funcionariosEquipes'],
  },
  {
    key: 'comissoes',
    labelPtBr: 'Motor de Comissões',
    descriptionPtBr: 'Regras de comissão (20%/25%/10%), matriz por vendedor e fechamento mensal.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: ['funcionariosEquipes'],
    impliedDisabledBy: ['funcionariosEquipes'],
  },
  {
    key: 'valesPendencias',
    labelPtBr: 'Vales e Adiantamentos',
    descriptionPtBr: 'Controle de vales de vendedores/fotógrafos e abatimento em acertos.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: ['funcionariosEquipes'],
    impliedDisabledBy: ['funcionariosEquipes'],
  },
  {
    key: 'funcionariosEquipes',
    labelPtBr: 'Funcionários e Equipes',
    descriptionPtBr: 'Cadastro de equipe, perfis e permissões. Desligar ativa automaticamente o Modo Vendedor Solo.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'frotaVeiculos',
    labelPtBr: 'Frota de Veículos',
    descriptionPtBr: 'Cadastro de carros da empresa, quilometragem e alertas de manutenção/troca de óleo.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'checklistFrota',
    labelPtBr: 'Checklist de Frota e KM Semanal',
    descriptionPtBr: 'Vistoria fotográfica de retirada (5 fotos) e bloqueio por atraso de KM.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: ['frotaVeiculos'],
    impliedDisabledBy: ['frotaVeiculos'],
  },
  {
    key: 'custosViagem',
    labelPtBr: 'Despesas e Custos Operacionais',
    descriptionPtBr: 'Lançamento e aprovação de despesas com comprovante fotográfico.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'agendaLembretes',
    labelPtBr: 'Minha Agenda e Lembretes',
    descriptionPtBr: 'Agenda unificada de visitas/compromissos com notificações locais e cache offline.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'radarEventosIa',
    labelPtBr: 'Radar de Eventos (IA Gemini)',
    descriptionPtBr: 'Busca inteligente de eventos por cidade/estado com Motor Híbrido Web BR + Gemini.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: [],
    impliedDisabledBy: [],
  },
  {
    key: 'prospectosRoi',
    labelPtBr: 'Meus Prospectos e ROI',
    descriptionPtBr: 'Gestão de eventos favoritados, prospecção comercial e estimativa de ROI.',
    category: 'GESTAO_EQUIPE_IA',
    categoryLabelPtBr: CATEGORY_LABELS_PT_BR.GESTAO_EQUIPE_IA,
    requires: ['radarEventosIa'],
    impliedDisabledBy: ['radarEventosIa'],
  },
]);

export function createFullFeatureFlags(): CompanyFeatureFlags {
  const flags = {} as CompanyFeatureFlags;
  for (const key of COMPANY_FEATURE_KEYS) {
    flags[key] = true;
  }
  return flags;
}

export const FULL_PRESET_FLAGS: Readonly<CompanyFeatureFlags> = Object.freeze(createFullFeatureFlags());

export const SOLO_SELLER_PRESET_FLAGS: Readonly<CompanyFeatureFlags> = Object.freeze({
  // Grupo A
  moduloFotografo: false,
  rotasLotes: false,
  estoqueVirgem: false,
  rebolo: false,
  estoqueCapas: false,
  trocaBooks: false,
  naoVenda: true,
  conferenciaQrBase: false,
  roteiroInteligente: true,

  // Grupo B
  pagamentoDinheiro: true,
  pagamentoPix: true,
  pagamentoDebito: true,
  pagamentoCredito: true,
  pagamentoMisto: true,
  crediario: true,
  boletosAsaas: true,
  renegociacao: true,
  serasa: true,
  conferenciaQrVenda: true,
  estornoVendas: true,

  // Grupo C
  saudeEmpresa: true,
  estatisticasBi: false,
  fechamentoDiario: false,
  comissoes: false,
  valesPendencias: false,
  funcionariosEquipes: false,
  frotaVeiculos: false,
  checklistFrota: false,
  custosViagem: true,
  agendaLembretes: true,
  radarEventosIa: false,
  prospectosRoi: false,
});

export const SIMPLE_SALES_PRESET_FLAGS: Readonly<CompanyFeatureFlags> = Object.freeze({
  // Grupo A
  moduloFotografo: false,
  rotasLotes: false,
  estoqueVirgem: false,
  rebolo: false,
  estoqueCapas: false,
  trocaBooks: false,
  naoVenda: true,
  conferenciaQrBase: false,
  roteiroInteligente: false,

  // Grupo B
  pagamentoDinheiro: true,
  pagamentoPix: true,
  pagamentoDebito: true,
  pagamentoCredito: true,
  pagamentoMisto: true,
  crediario: false,
  boletosAsaas: false,
  renegociacao: false,
  serasa: false,
  conferenciaQrVenda: false,
  estornoVendas: true,

  // Grupo C
  saudeEmpresa: false,
  estatisticasBi: false,
  fechamentoDiario: false,
  comissoes: false,
  valesPendencias: false,
  funcionariosEquipes: false,
  frotaVeiculos: false,
  checklistFrota: false,
  custosViagem: false,
  agendaLembretes: true,
  radarEventosIa: false,
  prospectosRoi: false,
});

export const MONTHLY_COMMISSION_PRESET_FLAGS: Readonly<CompanyFeatureFlags> = Object.freeze({
  // Grupo A (sem capas e sem rebolo por padrão; mantém fotógrafo, rotas, virgem e QR intactos)
  moduloFotografo: true,
  rotasLotes: true,
  estoqueVirgem: true,
  rebolo: false,
  estoqueCapas: false,
  trocaBooks: true,
  naoVenda: true,
  conferenciaQrBase: true,
  roteiroInteligente: true,

  // Grupo B (maquininha integrada + pagamentos completos + crediário opcional no padrão Hiper)
  pagamentoDinheiro: true,
  pagamentoPix: true,
  pagamentoDebito: true,
  pagamentoCredito: true,
  pagamentoMisto: true,
  crediario: true,
  boletosAsaas: true,
  renegociacao: true,
  serasa: true,
  conferenciaQrVenda: true,
  estornoVendas: true,

  // Grupo C (fechamento diário simples p/ repasse de espécie + fechamento mensal + vales assinados)
  saudeEmpresa: true,
  estatisticasBi: true,
  fechamentoDiario: true,
  comissoes: true,
  valesPendencias: true,
  funcionariosEquipes: true,
  frotaVeiculos: true,
  checklistFrota: true,
  custosViagem: true,
  agendaLembretes: true,
  radarEventosIa: true,
  prospectosRoi: true,
});

export const MONTHLY_COMMISSION_OPERATIONAL_DEFAULTS = Object.freeze({
  closingMode: 'MONTHLY' as const,
  closingCycleDay: 1,
  requireSaleReceiptPhoto: false,
  minBookSalePriceEnabled: true,
  minBookSalePriceCents: 30000,
  requireAdvanceSignature: true,
  autoDeductAdvancesOnClosing: true,
  showMonthlyExtractToStaff: true,
  enableBaseSalaryField: false,
});

export const COMPANY_PLAN_PRESETS: Record<
  Exclude<CompanyPlanPreset, 'CUSTOM'>,
  {
    code: Exclude<CompanyPlanPreset, 'CUSTOM'>;
    labelPtBr: string;
    descriptionPtBr: string;
    flags: Readonly<CompanyFeatureFlags>;
  }
> = {
  FULL: {
    code: 'FULL',
    labelPtBr: 'Completa (Full)',
    descriptionPtBr: 'Todas as 32 funcionalidades ativas: fotógrafos, rotas, virgem, rebolo, equipe, frota, crediário/Asaas e IA.',
    flags: FULL_PRESET_FLAGS,
  },
  MONTHLY_COMMISSION: {
    code: 'MONTHLY_COMMISSION',
    labelPtBr: 'Mensal / Comissionado & Vale (Modelo Fox)',
    descriptionPtBr:
      'Fechamento mensal com dia de corte editável, sem capas, foto opcional de respaldo na venda, trava mínima R$ 300 × qtd com liberação Admin, Vale Funcionário assinado e PDFs 365 dias.',
    flags: MONTHLY_COMMISSION_PRESET_FLAGS,
  },
  SOLO_SELLER: {
    code: 'SOLO_SELLER',
    labelPtBr: 'Vendedor Independente (Solo)',
    descriptionPtBr: 'Operação individual com ficha direta, vendas completas, crediário/boletos Asaas/Serasa, agenda e despesas — sem equipe, rotas, rebolo, frota ou IA.',
    flags: SOLO_SELLER_PRESET_FLAGS,
  },
  SIMPLE_SALES: {
    code: 'SIMPLE_SALES',
    labelPtBr: 'Vendas Simples (À Vista)',
    descriptionPtBr: 'Operação enxuta para vendas à vista (Dinheiro, Pix, Cartão), não-venda, estorno e agenda — sem crediário, boletos, equipe, frota ou IA.',
    flags: SIMPLE_SALES_PRESET_FLAGS,
  },
};

function flagsEqual(a: CompanyFeatureFlags, b: Readonly<CompanyFeatureFlags>): boolean {
  for (const key of COMPANY_FEATURE_KEYS) {
    if (a[key] !== b[key]) return false;
  }
  return true;
}

export function deducePlanPreset(flags: CompanyFeatureFlags): CompanyPlanPreset {
  if (flagsEqual(flags, FULL_PRESET_FLAGS)) return 'FULL';
  if (flagsEqual(flags, MONTHLY_COMMISSION_PRESET_FLAGS)) return 'MONTHLY_COMMISSION';
  if (flagsEqual(flags, SOLO_SELLER_PRESET_FLAGS)) return 'SOLO_SELLER';
  if (flagsEqual(flags, SIMPLE_SALES_PRESET_FLAGS)) return 'SIMPLE_SALES';
  return 'CUSTOM';
}

function countEnabled(flags: CompanyFeatureFlags): number {
  let count = 0;
  for (const key of COMPANY_FEATURE_KEYS) {
    if (flags[key]) count++;
  }
  return count;
}

/**
 * Normaliza e valida flags/preset vindos do SuperAdmin aplicando todas as dependências casadas.
 */
export function normalizeAndValidateCompanyFeatures(
  inputFlags?: Partial<Record<string, unknown>> | null,
  inputPreset?: string | null,
  baseFlags?: CompanyFeatureFlags | null
): ResolvedCompanyFeatures {
  const rawPreset = typeof inputPreset === 'string' ? inputPreset.trim().toUpperCase() : '';
  const validPreset = (['FULL', 'MONTHLY_COMMISSION', 'SOLO_SELLER', 'SIMPLE_SALES', 'CUSTOM'] as const).includes(
    rawPreset as CompanyPlanPreset
  )
    ? (rawPreset as CompanyPlanPreset)
    : null;

  let seed: CompanyFeatureFlags;
  if (validPreset === 'FULL') {
    seed = { ...FULL_PRESET_FLAGS };
  } else if (validPreset === 'MONTHLY_COMMISSION') {
    seed = { ...MONTHLY_COMMISSION_PRESET_FLAGS };
  } else if (validPreset === 'SOLO_SELLER') {
    seed = { ...SOLO_SELLER_PRESET_FLAGS };
  } else if (validPreset === 'SIMPLE_SALES') {
    seed = { ...SIMPLE_SALES_PRESET_FLAGS };
  } else if (baseFlags) {
    seed = { ...baseFlags };
  } else {
    seed = createFullFeatureFlags();
  }

  // Sobrescreve somente as chaves booleanas explícitas enviadas em inputFlags
  if (inputFlags && typeof inputFlags === 'object' && !Array.isArray(inputFlags)) {
    for (const key of COMPANY_FEATURE_KEYS) {
      if (typeof inputFlags[key] === 'boolean') {
        seed[key] = inputFlags[key] as boolean;
      }
    }
  }

  // ── 1. Cascata de Equipe / Modo Solo ────────────────────────────────────────
  if (!seed.funcionariosEquipes) {
    seed.moduloFotografo = false;
    seed.rotasLotes = false;
    seed.estoqueVirgem = false;
    seed.rebolo = false;
    seed.trocaBooks = false;
    seed.conferenciaQrBase = false;
    seed.valesPendencias = false;
    seed.comissoes = false;
    seed.fechamentoDiario = false;
  }

  // ── 2. Cascata de Rotas e Lotes ─────────────────────────────────────────────
  if (!seed.rotasLotes) {
    seed.moduloFotografo = false;
    seed.estoqueVirgem = false;
    seed.rebolo = false;
    seed.trocaBooks = false;
    seed.conferenciaQrBase = false;
  }

  // Se Rotas/Lotes estiver ativo, exige ao menos 1 ciclo de book (Virgem ou Rebolo)
  if (seed.rotasLotes && !seed.estoqueVirgem && !seed.rebolo) {
    throw new CompanyFeaturesValidationError(
      'BOOK_CYCLE_REQUIRED',
      'Quando Rotas e Lotes está ativo, mantenha ao menos Estoque Virgem ou Rebolo habilitado.'
    );
  }

  // ── 3. Cascata de Crediário, Boletos Asaas e Serasa ─────────────────────────
  if (!seed.crediario) {
    seed.boletosAsaas = false;
    seed.renegociacao = false;
    seed.serasa = false;
  }
  if (!seed.boletosAsaas) {
    seed.serasa = false;
  }

  // ── 4. Cascata de Frota e IA ────────────────────────────────────────────────
  if (!seed.frotaVeiculos) {
    seed.checklistFrota = false;
  }
  if (!seed.radarEventosIa) {
    seed.prospectosRoi = false;
  }

  // ── 5. Validação de Formas de Pagamento Mínimas e Misto ─────────────────────
  const activePrimaryPayments = [
    seed.pagamentoDinheiro,
    seed.pagamentoPix,
    seed.pagamentoDebito,
    seed.pagamentoCredito,
    seed.crediario,
  ].filter(Boolean).length;

  if (activePrimaryPayments === 0) {
    throw new CompanyFeaturesValidationError(
      'PAYMENT_METHOD_REQUIRED',
      'Pelo menos uma forma de pagamento principal (Dinheiro, Pix, Débito, Crédito ou Crediário) deve permanecer ativa.'
    );
  }

  if (seed.pagamentoMisto && activePrimaryPayments < 2) {
    seed.pagamentoMisto = false;
  }

  const deducedPreset = deducePlanPreset(seed);
  return {
    planPreset: deducedPreset,
    features: seed,
    soloMode: !seed.funcionariosEquipes,
    enabledCount: countEnabled(seed),
    totalCount: COMPANY_FEATURE_KEYS.length,
  };
}

/**
 * Resolve flags gravadas no banco com 100% de retrocompatibilidade:
 * - featureFlags == null -> FULL (todas as 32 chaves true)
 * - chaves novas ausentes no JSON salvo -> true (nunca quebra empresa antiga após nova versão)
 */
export function resolveCompanyFeatures(
  storedFlags: unknown,
  storedPreset?: string | null
): ResolvedCompanyFeatures {
  if (!storedFlags || typeof storedFlags !== 'object' || Array.isArray(storedFlags)) {
    const rawPreset = typeof storedPreset === 'string' ? storedPreset.trim().toUpperCase() : 'FULL';
    if (rawPreset === 'SOLO_SELLER') {
      const f = { ...SOLO_SELLER_PRESET_FLAGS };
      return {
        planPreset: 'SOLO_SELLER',
        features: f,
        soloMode: true,
        enabledCount: countEnabled(f),
        totalCount: COMPANY_FEATURE_KEYS.length,
      };
    }
    if (rawPreset === 'SIMPLE_SALES') {
      const f = { ...SIMPLE_SALES_PRESET_FLAGS };
      return {
        planPreset: 'SIMPLE_SALES',
        features: f,
        soloMode: true,
        enabledCount: countEnabled(f),
        totalCount: COMPANY_FEATURE_KEYS.length,
      };
    }
    const f = createFullFeatureFlags();
    return {
      planPreset: 'FULL',
      features: f,
      soloMode: false,
      enabledCount: COMPANY_FEATURE_KEYS.length,
      totalCount: COMPANY_FEATURE_KEYS.length,
    };
  }

  const rawRecord = storedFlags as Record<string, unknown>;
  const merged = createFullFeatureFlags();
  for (const key of COMPANY_FEATURE_KEYS) {
    if (typeof rawRecord[key] === 'boolean') {
      merged[key] = rawRecord[key] as boolean;
    }
  }

  try {
    return normalizeAndValidateCompanyFeatures(merged, 'CUSTOM');
  } catch {
    const fallback = createFullFeatureFlags();
    return {
      planPreset: 'FULL',
      features: fallback,
      soloMode: false,
      enabledCount: COMPANY_FEATURE_KEYS.length,
      totalCount: COMPANY_FEATURE_KEYS.length,
    };
  }
}

export function getCompanyFeatureCatalogPayload() {
  return {
    totalFeatures: COMPANY_FEATURE_KEYS.length,
    categories: (Object.keys(CATEGORY_LABELS_PT_BR) as CompanyFeatureCategory[]).map((code) => ({
      code,
      labelPtBr: CATEGORY_LABELS_PT_BR[code],
    })),
    presets: [
      COMPANY_PLAN_PRESETS.FULL,
      COMPANY_PLAN_PRESETS.SOLO_SELLER,
      COMPANY_PLAN_PRESETS.SIMPLE_SALES,
    ],
    features: COMPANY_FEATURE_CATALOG,
  };
}

// ── Cache curto em memória com invalidação imediata ao editar empresa ─────────
interface CachedFeaturesEntry {
  resolved: ResolvedCompanyFeatures;
  expiresAt: number;
}

const FEATURES_CACHE_TTL_MS = 15_000;
const featuresCache = new Map<string, CachedFeaturesEntry>();

export function invalidateCompanyFeaturesCache(companyId?: string | null): void {
  if (!companyId) {
    featuresCache.clear();
    return;
  }
  featuresCache.delete(companyId);
}

export async function getCompanyFeaturesById(
  companyId: string,
  options?: { skipCache?: boolean }
): Promise<ResolvedCompanyFeatures> {
  const now = Date.now();
  if (!options?.skipCache) {
    const cached = featuresCache.get(companyId);
    if (cached && cached.expiresAt > now) {
      return cached.resolved;
    }
  }

  const company = await prisma.company.findUnique({
    where: { id: companyId },
    select: { planPreset: true, featureFlags: true },
  });

  const resolved = resolveCompanyFeatures(company?.featureFlags ?? null, company?.planPreset ?? 'FULL');
  featuresCache.set(companyId, {
    resolved,
    expiresAt: now + FEATURES_CACHE_TTL_MS,
  });
  return resolved;
}

/**
 * Verifica se o perfil do usuário pode operar dado o plano/módulos ativos da empresa.
 */
export function checkRoleAllowedForCompanyFeatures(
  role: string | null | undefined,
  features: CompanyFeatureFlags
): { allowed: boolean; feature?: CompanyFeatureKey; message?: string } {
  const upperRole = String(role || '').toUpperCase();
  if (['SUPER_ADMIN', 'ADMIN', 'COMPANY_ADMIN'].includes(upperRole)) {
    return { allowed: true };
  }
  if (!features.funcionariosEquipes) {
    return {
      allowed: false,
      feature: 'funcionariosEquipes',
      message: 'Acesso de funcionários desabilitado: esta empresa opera em Modo Vendedor Solo.',
    };
  }
  if (upperRole === 'PHOTOGRAPHER' && !features.moduloFotografo) {
    return {
      allowed: false,
      feature: 'moduloFotografo',
      message: 'Módulo Fotógrafo está desabilitado no plano atual da empresa.',
    };
  }
  return { allowed: true };
}

/**
 * Mapeia o código de forma de pagamento de venda para a respectiva feature flag.
 */
export function resolvePaymentMethodFeatureKey(rawMethod: unknown): CompanyFeatureKey | null {
  const normalized = String(rawMethod || '')
    .trim()
    .toUpperCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '');

  if (!normalized) return null;
  if (normalized === 'CASH' || normalized === 'DINHEIRO' || normalized === 'ESPECIE') {
    return 'pagamentoDinheiro';
  }
  if (normalized === 'PIX') {
    return 'pagamentoPix';
  }
  if (normalized === 'DEBIT' || normalized === 'DEBITO' || normalized === 'CARTAO_DEBITO' || normalized === 'DEBIT_CARD') {
    return 'pagamentoDebito';
  }
  if (normalized === 'CREDIT' || normalized === 'CREDITO' || normalized === 'CARTAO_CREDITO' || normalized === 'CREDIT_CARD') {
    return 'pagamentoCredito';
  }
  if (normalized === 'CREDIARIO' || normalized === 'PARCELADO') {
    return 'crediario';
  }
  if (normalized === 'MIXED' || normalized === 'MISTO') {
    return 'pagamentoMisto';
  }
  return null;
}

export function getFeatureLabelPtBr(featureKey: CompanyFeatureKey): string {
  const entry = COMPANY_FEATURE_CATALOG.find((f) => f.key === featureKey);
  return entry ? entry.labelPtBr : featureKey;
}
