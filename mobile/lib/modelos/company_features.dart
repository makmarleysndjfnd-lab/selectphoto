import 'package:flutter/foundation.dart';

/// Definição de um módulo/funcionalidade configurável por empresa no Lumora.
@immutable
class CompanyFeatureDefinition {
  final String key;
  final String labelPtBr;
  final String descriptionPtBr;
  final String category; // ESTOQUE_FLUXO | VENDAS_PAGAMENTOS | GESTAO_EQUIPE_IA
  final List<String> requires;
  final List<String> disablesWhenOff;

  const CompanyFeatureDefinition({
    required this.key,
    required this.labelPtBr,
    required this.descriptionPtBr,
    required this.category,
    this.requires = const [],
    this.disablesWhenOff = const [],
  });
}

@immutable
class CompanyFeatureToggleResult {
  final Map<String, bool> flags;
  final String deducedPreset;
  final List<String> autoChangedKeys;
  final String? validationError;

  const CompanyFeatureToggleResult({
    required this.flags,
    required this.deducedPreset,
    this.autoChangedKeys = const [],
    this.validationError,
  });

  bool get isValid => validationError == null;
}

/// Modelo imutável com as 32 flags canônicas da empresa logada.
/// Retrocompatibilidade absoluta: chaves ausentes ou null assumem `true`.
@immutable
class CompanyFeatures {
  final String planPreset; // FULL | SOLO_SELLER | SIMPLE_SALES | CUSTOM
  final bool soloMode;
  final Map<String, bool> flags;

  const CompanyFeatures({
    required this.planPreset,
    required this.soloMode,
    required this.flags,
  });

  factory CompanyFeatures.full() {
    return CompanyFeatures(
      planPreset: 'FULL',
      soloMode: false,
      flags: Map<String, bool>.unmodifiable(CompanyFeaturesEngine.fullPresetFlags),
    );
  }

  factory CompanyFeatures.fromJson(Map<String, dynamic>? json, {String? presetFallback}) {
    if (json == null) {
      final preset = (presetFallback ?? 'FULL').toUpperCase();
      if (preset == 'SOLO_SELLER' || preset == 'SIMPLE_SALES' || preset == 'MONTHLY_COMMISSION') {
        final presetFlags = CompanyFeaturesEngine.applyPreset(preset);
        return CompanyFeatures(
          planPreset: preset,
          soloMode: !(presetFlags['funcionariosEquipes'] ?? true),
          flags: Map<String, bool>.unmodifiable(presetFlags),
        );
      }
      return CompanyFeatures.full();
    }

    final resolved = <String, bool>{};
    for (final def in CompanyFeaturesEngine.catalog) {
      final raw = json[def.key];
      resolved[def.key] = raw is bool ? raw : true;
    }

    final preset = (presetFallback != null && presetFallback.trim().isNotEmpty)
        ? presetFallback.trim().toUpperCase()
        : CompanyFeaturesEngine.deducePreset(resolved);
    final solo = !(resolved['funcionariosEquipes'] ?? true);

    return CompanyFeatures(
      planPreset: preset,
      soloMode: solo,
      flags: Map<String, bool>.unmodifiable(resolved),
    );
  }

  factory CompanyFeatures.fromSessionPayload(Map<String, dynamic> payload) {
    final rawFlags = payload['companyFeatures'] ?? payload['featureFlags'];
    final preset = payload['planPreset']?.toString();
    final mapFlags = rawFlags is Map
        ? rawFlags.map((k, v) => MapEntry(k.toString(), v))
        : null;
    final parsed = CompanyFeatures.fromJson(mapFlags, presetFallback: preset);
    if (payload['soloMode'] is bool && payload['soloMode'] != parsed.soloMode) {
      return CompanyFeatures(
        planPreset: parsed.planPreset,
        soloMode: payload['soloMode'] as bool,
        flags: parsed.flags,
      );
    }
    return parsed;
  }

  bool isEnabled(String key) => flags[key] ?? true;

  int get totalCount => CompanyFeaturesEngine.catalog.length;
  int get enabledCount => flags.values.where((v) => v).length;

  // Grupo A — Produção, Estoque e Fluxo (9)
  bool get moduloFotografo => isEnabled('moduloFotografo');
  bool get rotasLotes => isEnabled('rotasLotes');
  bool get estoqueVirgem => isEnabled('estoqueVirgem');
  bool get rebolo => isEnabled('rebolo');
  bool get estoqueCapas => isEnabled('estoqueCapas');
  bool get trocaBooks => isEnabled('trocaBooks');
  bool get naoVenda => isEnabled('naoVenda');
  bool get conferenciaQrBase => isEnabled('conferenciaQrBase');
  bool get roteiroInteligente => isEnabled('roteiroInteligente');

  // Grupo B — Vendas, Pagamentos e Cobrança (11)
  bool get pagamentoDinheiro => isEnabled('pagamentoDinheiro');
  bool get pagamentoPix => isEnabled('pagamentoPix');
  bool get pagamentoDebito => isEnabled('pagamentoDebito');
  bool get pagamentoCredito => isEnabled('pagamentoCredito');
  bool get pagamentoMisto => isEnabled('pagamentoMisto');
  bool get crediario => isEnabled('crediario');
  bool get boletosAsaas => isEnabled('boletosAsaas');
  bool get renegociacao => isEnabled('renegociacao');
  bool get serasa => isEnabled('serasa');
  bool get conferenciaQrVenda => isEnabled('conferenciaQrVenda');
  bool get estornoVendas => isEnabled('estornoVendas');

  // Grupo C — Gestão, Equipe, Frota e Inteligência (12)
  bool get saudeEmpresa => isEnabled('saudeEmpresa');
  bool get estatisticasBi => isEnabled('estatisticasBi');
  bool get fechamentoDiario => isEnabled('fechamentoDiario');
  bool get comissoes => isEnabled('comissoes');
  bool get valesPendencias => isEnabled('valesPendencias');
  bool get funcionariosEquipes => isEnabled('funcionariosEquipes');
  bool get frotaVeiculos => isEnabled('frotaVeiculos');
  bool get checklistFrota => isEnabled('checklistFrota');
  bool get custosViagem => isEnabled('custosViagem');
  bool get agendaLembretes => isEnabled('agendaLembretes');
  bool get radarEventosIa => isEnabled('radarEventosIa');
  bool get prospectosRoi => isEnabled('prospectosRoi');

  /// Retorna true se o método de pagamento informado está ativo no plano da empresa.
  bool isPaymentMethodEnabled(String method) {
    switch (method.toUpperCase()) {
      case 'CASH':
      case 'DINHEIRO':
        return pagamentoDinheiro;
      case 'PIX':
        return pagamentoPix;
      case 'DEBIT':
      case 'DEBIT_CARD':
      case 'DEBITO':
        return pagamentoDebito;
      case 'CREDIT':
      case 'CREDIT_CARD':
      case 'CREDITO':
        return pagamentoCredito;
      case 'CREDIARIO':
      case 'BOLETO':
      case 'INSTALLMENT':
        return crediario;
      case 'SPLIT':
      case 'MIXED':
      case 'MISTO':
        return pagamentoMisto;
      default:
        return true;
    }
  }

  Map<String, dynamic> toJson() => {
        'planPreset': planPreset,
        'soloMode': soloMode,
        'companyFeatures': flags,
      };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CompanyFeatures &&
        other.planPreset == planPreset &&
        other.soloMode == soloMode &&
        mapEquals(other.flags, flags);
  }

  @override
  int get hashCode => Object.hash(planPreset, soloMode, Object.hashAllUnordered(flags.entries.map((e) => Object.hash(e.key, e.value))));
}

/// Motor cliente espelhando 100% o `companyFeaturesService.ts` do backend
/// para validação instantânea no configurador do SuperAdmin.
class CompanyFeaturesEngine {
  static const List<String> primaryPaymentKeys = [
    'pagamentoDinheiro',
    'pagamentoPix',
    'pagamentoDebito',
    'pagamentoCredito',
    'crediario',
  ];

  static const Map<String, String> categoryLabels = {
    'ESTOQUE_FLUXO': 'Produção, Estoque e Fluxo',
    'VENDAS_PAGAMENTOS': 'Vendas, Pagamentos e Cobrança',
    'GESTAO_EQUIPE_IA': 'Gestão, Equipe, Frota e Inteligência',
  };

  static const List<CompanyFeatureDefinition> catalog = [
    // Grupo A (9)
    CompanyFeatureDefinition(
      key: 'moduloFotografo',
      labelPtBr: 'Módulo Fotógrafo',
      descriptionPtBr: 'Captura em campo, abertura de sessões de lote e perfil Fotógrafo.',
      category: 'ESTOQUE_FLUXO',
      requires: ['funcionariosEquipes', 'rotasLotes'],
    ),
    CompanyFeatureDefinition(
      key: 'rotasLotes',
      labelPtBr: 'Rotas e Lotes',
      descriptionPtBr: 'Ciclo de lotes de captura, liberação gráfica e distribuição por rota.',
      category: 'ESTOQUE_FLUXO',
      requires: ['funcionariosEquipes'],
      disablesWhenOff: ['moduloFotografo', 'estoqueVirgem', 'rebolo', 'trocaBooks', 'conferenciaQrBase'],
    ),
    CompanyFeatureDefinition(
      key: 'estoqueVirgem',
      labelPtBr: 'Estoque Virgem',
      descriptionPtBr: 'Controle de books novos/virgens em estoque e viagem.',
      category: 'ESTOQUE_FLUXO',
      requires: ['rotasLotes'],
    ),
    CompanyFeatureDefinition(
      key: 'rebolo',
      labelPtBr: 'Rebolo (Repescagem)',
      descriptionPtBr: 'Reaproveitamento e redistribuição de fichas de não-venda.',
      category: 'ESTOQUE_FLUXO',
      requires: ['rotasLotes'],
    ),
    CompanyFeatureDefinition(
      key: 'estoqueCapas',
      labelPtBr: 'Estoque de Capas',
      descriptionPtBr: 'Controle de saldo e baixa automática de capas nas vendas.',
      category: 'ESTOQUE_FLUXO',
    ),
    CompanyFeatureDefinition(
      key: 'trocaBooks',
      labelPtBr: 'Troca de Books entre Vendedores',
      descriptionPtBr: 'Transferência direta de fichas entre vendedores da mesma empresa.',
      category: 'ESTOQUE_FLUXO',
      requires: ['funcionariosEquipes', 'rotasLotes'],
    ),
    CompanyFeatureDefinition(
      key: 'naoVenda',
      labelPtBr: 'Registro de Não-Venda',
      descriptionPtBr: 'Registrar recusa/ausência com assinatura em tela cheia.',
      category: 'ESTOQUE_FLUXO',
    ),
    CompanyFeatureDefinition(
      key: 'conferenciaQrBase',
      labelPtBr: 'Conferência QR na Base',
      descriptionPtBr: 'Leitura de QR Code no recebimento físico de devoluções na base.',
      category: 'ESTOQUE_FLUXO',
      requires: ['rotasLotes'],
    ),
    CompanyFeatureDefinition(
      key: 'roteiroInteligente',
      labelPtBr: 'Roteiro Inteligente (Mapa)',
      descriptionPtBr: 'Otimização de visitas e roteiro geográfico de fichas.',
      category: 'ESTOQUE_FLUXO',
    ),

    // Grupo B (11)
    CompanyFeatureDefinition(
      key: 'pagamentoDinheiro',
      labelPtBr: 'Pagamento em Dinheiro',
      descriptionPtBr: 'Permite registrar vendas pagas em espécie.',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'pagamentoPix',
      labelPtBr: 'Pagamento via Pix',
      descriptionPtBr: 'Permite registrar vendas pagas via Pix (com chave da empresa).',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'pagamentoDebito',
      labelPtBr: 'Cartão de Débito',
      descriptionPtBr: 'Permite registrar vendas pagas no cartão de débito.',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'pagamentoCredito',
      labelPtBr: 'Cartão de Crédito',
      descriptionPtBr: 'Permite registrar vendas pagas no cartão de crédito.',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'pagamentoMisto',
      labelPtBr: 'Pagamento Misto (Split)',
      descriptionPtBr: 'Combina duas ou mais formas de pagamento na mesma venda.',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'crediario',
      labelPtBr: 'Crediário Próprio',
      descriptionPtBr: 'Parcelamento próprio, carteira de cobrança e controle de parcelas.',
      category: 'VENDAS_PAGAMENTOS',
      disablesWhenOff: ['boletosAsaas', 'renegociacao', 'serasa'],
    ),
    CompanyFeatureDefinition(
      key: 'boletosAsaas',
      labelPtBr: 'Boletos e Cobrança Asaas',
      descriptionPtBr: 'Emissão de boletos bancários e webhooks via API exclusiva Asaas.',
      category: 'VENDAS_PAGAMENTOS',
      requires: ['crediario'],
      disablesWhenOff: ['serasa'],
    ),
    CompanyFeatureDefinition(
      key: 'renegociacao',
      labelPtBr: 'Renegociação de Crediário',
      descriptionPtBr: 'Permite renegociar parcelas vencidas e gerar novo cronograma.',
      category: 'VENDAS_PAGAMENTOS',
      requires: ['crediario'],
    ),
    CompanyFeatureDefinition(
      key: 'serasa',
      labelPtBr: 'Negativação Serasa (STJ)',
      descriptionPtBr: 'Solicitação e baixa de negativação integrada ao Asaas.',
      category: 'VENDAS_PAGAMENTOS',
      requires: ['crediario', 'boletosAsaas'],
    ),
    CompanyFeatureDefinition(
      key: 'conferenciaQrVenda',
      labelPtBr: 'Confirmação QR Pós-Venda',
      descriptionPtBr: 'Emissão do QR Code de confirmação de compra e avaliação pelo cliente.',
      category: 'VENDAS_PAGAMENTOS',
    ),
    CompanyFeatureDefinition(
      key: 'estornoVendas',
      labelPtBr: 'Estorno e Cancelamento de Vendas',
      descriptionPtBr: 'Permite estornar ou cancelar vendas registradas com trilha de auditoria.',
      category: 'VENDAS_PAGAMENTOS',
    ),

    // Grupo C (12)
    CompanyFeatureDefinition(
      key: 'saudeEmpresa',
      labelPtBr: 'Saúde Financeira e Caixa',
      descriptionPtBr: 'Painel de saúde financeira, fluxo de caixa e indicadores líquidos.',
      category: 'GESTAO_EQUIPE_IA',
    ),
    CompanyFeatureDefinition(
      key: 'estatisticasBi',
      labelPtBr: 'Estatísticas e BI',
      descriptionPtBr: 'Rankings de cidades, clientes, conversão e insights estratégicos.',
      category: 'GESTAO_EQUIPE_IA',
    ),
    CompanyFeatureDefinition(
      key: 'fechamentoDiario',
      labelPtBr: 'Fechamento Diário e Cidades',
      descriptionPtBr: 'Prestação de contas diária, repasses e encerramento de cidades.',
      category: 'GESTAO_EQUIPE_IA',
      requires: ['funcionariosEquipes'],
    ),
    CompanyFeatureDefinition(
      key: 'comissoes',
      labelPtBr: 'Comissões de Equipe',
      descriptionPtBr: 'Cálculo, fechamento mensal e pagamento de comissões de vendedores.',
      category: 'GESTAO_EQUIPE_IA',
      requires: ['funcionariosEquipes'],
    ),
    CompanyFeatureDefinition(
      key: 'valesPendencias',
      labelPtBr: 'Vales e Pendências',
      descriptionPtBr: 'Adiantamentos, lançamentos e quitação de vales de funcionários.',
      category: 'GESTAO_EQUIPE_IA',
      requires: ['funcionariosEquipes'],
    ),
    CompanyFeatureDefinition(
      key: 'funcionariosEquipes',
      labelPtBr: 'Funcionários e Equipes',
      descriptionPtBr: 'Cadastro de equipe. Desligar ativa o Modo Vendedor Solo no Admin.',
      category: 'GESTAO_EQUIPE_IA',
      disablesWhenOff: [
        'moduloFotografo',
        'rotasLotes',
        'estoqueVirgem',
        'rebolo',
        'trocaBooks',
        'conferenciaQrBase',
        'valesPendencias',
        'comissoes',
        'fechamentoDiario',
      ],
    ),
    CompanyFeatureDefinition(
      key: 'frotaVeiculos',
      labelPtBr: 'Frota de Veículos',
      descriptionPtBr: 'Cadastro de carros da empresa, manutenção e alertas de óleo.',
      category: 'GESTAO_EQUIPE_IA',
      disablesWhenOff: ['checklistFrota'],
    ),
    CompanyFeatureDefinition(
      key: 'checklistFrota',
      labelPtBr: 'Checklist e KM de Frota',
      descriptionPtBr: 'Vistoria fotográfica de retirada/devolução e cobrança semanal de KM.',
      category: 'GESTAO_EQUIPE_IA',
      requires: ['frotaVeiculos'],
    ),
    CompanyFeatureDefinition(
      key: 'custosViagem',
      labelPtBr: 'Custos e Despesas de Viagem',
      descriptionPtBr: 'Lançamento e aprovação de despesas de combustível, hotel e viagem.',
      category: 'GESTAO_EQUIPE_IA',
    ),
    CompanyFeatureDefinition(
      key: 'agendaLembretes',
      labelPtBr: 'Agenda e Lembretes',
      descriptionPtBr: 'Agendamento de retornos a clientes e compromissos com notificação.',
      category: 'GESTAO_EQUIPE_IA',
    ),
    CompanyFeatureDefinition(
      key: 'radarEventosIa',
      labelPtBr: 'Radar de Eventos IA',
      descriptionPtBr: 'Busca inteligente de eventos regionais e estaduais com IA Gemini.',
      category: 'GESTAO_EQUIPE_IA',
      disablesWhenOff: ['prospectosRoi'],
    ),
    CompanyFeatureDefinition(
      key: 'prospectosRoi',
      labelPtBr: 'Prospectos e Aprovação de ROI',
      descriptionPtBr: 'Gestão de eventos favoritados, simulação de ROI e aprovações.',
      category: 'GESTAO_EQUIPE_IA',
      requires: ['radarEventosIa'],
    ),
  ];

  static Map<String, bool> get fullPresetFlags => {
        for (final def in catalog) def.key: true,
      };

  static Map<String, bool> get monthlyCommissionPresetFlags => {
        for (final def in catalog)
          def.key: (def.key != 'estoqueCapas' && def.key != 'rebolo'),
      };

  static const Map<String, bool> soloSellerPresetFlags = {
    'moduloFotografo': false,
    'rotasLotes': false,
    'estoqueVirgem': false,
    'rebolo': false,
    'estoqueCapas': false,
    'trocaBooks': false,
    'naoVenda': true,
    'conferenciaQrBase': false,
    'roteiroInteligente': true,
    'pagamentoDinheiro': true,
    'pagamentoPix': true,
    'pagamentoDebito': true,
    'pagamentoCredito': true,
    'pagamentoMisto': true,
    'crediario': true,
    'boletosAsaas': true,
    'renegociacao': true,
    'serasa': true,
    'conferenciaQrVenda': true,
    'estornoVendas': true,
    'saudeEmpresa': true,
    'estatisticasBi': false,
    'fechamentoDiario': false,
    'comissoes': false,
    'valesPendencias': false,
    'funcionariosEquipes': false,
    'frotaVeiculos': false,
    'checklistFrota': false,
    'custosViagem': true,
    'agendaLembretes': true,
    'radarEventosIa': false,
    'prospectosRoi': false,
  };

  static const Map<String, bool> simpleSalesPresetFlags = {
    'moduloFotografo': false,
    'rotasLotes': false,
    'estoqueVirgem': false,
    'rebolo': false,
    'estoqueCapas': false,
    'trocaBooks': false,
    'naoVenda': true,
    'conferenciaQrBase': false,
    'roteiroInteligente': false,
    'pagamentoDinheiro': true,
    'pagamentoPix': true,
    'pagamentoDebito': true,
    'pagamentoCredito': true,
    'pagamentoMisto': true,
    'crediario': false,
    'boletosAsaas': false,
    'renegociacao': false,
    'serasa': false,
    'conferenciaQrVenda': false,
    'estornoVendas': true,
    'saudeEmpresa': false,
    'estatisticasBi': false,
    'fechamentoDiario': false,
    'comissoes': false,
    'valesPendencias': false,
    'funcionariosEquipes': false,
    'frotaVeiculos': false,
    'checklistFrota': false,
    'custosViagem': false,
    'agendaLembretes': true,
    'radarEventosIa': false,
    'prospectosRoi': false,
  };

  static Map<String, bool> applyPreset(String preset) {
    switch (preset.toUpperCase()) {
      case 'SOLO_SELLER':
        return Map<String, bool>.from(soloSellerPresetFlags);
      case 'SIMPLE_SALES':
        return Map<String, bool>.from(simpleSalesPresetFlags);
      case 'MONTHLY_COMMISSION':
        return Map<String, bool>.from(monthlyCommissionPresetFlags);
      case 'FULL':
      default:
        return fullPresetFlags;
    }
  }

  static String deducePreset(Map<String, bool> flags) {
    if (mapEquals(flags, fullPresetFlags)) return 'FULL';
    if (mapEquals(flags, monthlyCommissionPresetFlags)) return 'MONTHLY_COMMISSION';
    if (mapEquals(flags, soloSellerPresetFlags)) return 'SOLO_SELLER';
    if (mapEquals(flags, simpleSalesPresetFlags)) return 'SIMPLE_SALES';
    return 'CUSTOM';
  }

  static String presetLabelPtBr(String preset) {
    switch (preset.toUpperCase()) {
      case 'FULL':
        return 'Plano Completo';
      case 'MONTHLY_COMMISSION':
        return 'Mensal / Fox Fotos';
      case 'SOLO_SELLER':
        return 'Vendedor Solo';
      case 'SIMPLE_SALES':
        return 'Vendas Simples';
      case 'CUSTOM':
      default:
        return 'Personalizado';
    }
  }

  static String? disabledReasonFor(String key, Map<String, bool> flags) {
    final def = catalog.firstWhere(
      (d) => d.key == key,
      orElse: () => const CompanyFeatureDefinition(
        key: '',
        labelPtBr: '',
        descriptionPtBr: '',
        category: '',
      ),
    );
    if (def.key.isEmpty) return null;

    if (key == 'pagamentoMisto') {
      final activePayments = primaryPaymentKeys.where((k) => flags[k] == true).length;
      if (activePayments < 2) {
        return 'Requer ao menos 2 formas de pagamento ativas.';
      }
    }

    for (final reqKey in def.requires) {
      if (flags[reqKey] != true) {
        final parent = catalog.firstWhere((d) => d.key == reqKey);
        return 'Requer "${parent.labelPtBr}" ativo.';
      }
    }
    return null;
  }

  /// Aplica uma alteração em `key` com todas as regras casadas do backend.
  static CompanyFeatureToggleResult applyToggle(
    Map<String, bool> current,
    String key,
    bool nextValue,
  ) {
    final next = <String, bool>{
      for (final def in catalog) def.key: current[def.key] ?? true,
    };
    final before = Map<String, bool>.from(next);
    next[key] = nextValue;

    // 1. Se ligando um filho, liga automaticamente seus pré-requisitos
    if (nextValue) {
      void enableParents(String targetKey) {
        final def = catalog.firstWhere(
          (d) => d.key == targetKey,
          orElse: () => const CompanyFeatureDefinition(
            key: '',
            labelPtBr: '',
            descriptionPtBr: '',
            category: '',
          ),
        );
        for (final reqKey in def.requires) {
          if (next[reqKey] != true) {
            next[reqKey] = true;
            enableParents(reqKey);
          }
        }
      }

      enableParents(key);

      // Se ligou rotasLotes e ambos estoqueVirgem/rebolo estavam off, liga estoqueVirgem
      if (next['rotasLotes'] == true &&
          next['estoqueVirgem'] != true &&
          next['rebolo'] != true) {
        next['estoqueVirgem'] = true;
      }

      // Se tentou ligar pagamentoMisto com menos de 2 formas ativas
      if (key == 'pagamentoMisto') {
        final activePayments =
            primaryPaymentKeys.where((k) => next[k] == true).length;
        if (activePayments < 2) {
          return CompanyFeatureToggleResult(
            flags: before,
            deducedPreset: deducePreset(before),
            validationError:
                'Ative pelo menos 2 formas de pagamento antes de habilitar Pagamento Misto.',
          );
        }
      }
    }

    // 2. Cascatas ao desligar pais
    if (next['funcionariosEquipes'] != true) {
      for (final k in const [
        'moduloFotografo',
        'rotasLotes',
        'estoqueVirgem',
        'rebolo',
        'trocaBooks',
        'conferenciaQrBase',
        'valesPendencias',
        'comissoes',
        'fechamentoDiario',
      ]) {
        next[k] = false;
      }
    }

    if (next['rotasLotes'] != true) {
      for (final k in const [
        'moduloFotografo',
        'estoqueVirgem',
        'rebolo',
        'trocaBooks',
        'conferenciaQrBase',
      ]) {
        next[k] = false;
      }
    }

    if (next['crediario'] != true) {
      next['boletosAsaas'] = false;
      next['renegociacao'] = false;
      next['serasa'] = false;
    }

    if (next['boletosAsaas'] != true) {
      next['serasa'] = false;
    }

    if (next['frotaVeiculos'] != true) {
      next['checklistFrota'] = false;
    }

    if (next['radarEventosIa'] != true) {
      next['prospectosRoi'] = false;
    }

    // 3. Regras obrigatórias (bloqueios de validação)
    final activePayments =
        primaryPaymentKeys.where((k) => next[k] == true).length;
    if (activePayments < 1) {
      return CompanyFeatureToggleResult(
        flags: before,
        deducedPreset: deducePreset(before),
        validationError:
            'A empresa precisa manter pelo menos 1 forma de pagamento ativa (Dinheiro, Pix, Débito, Crédito ou Crediário).',
      );
    }

    if (activePayments < 2) {
      next['pagamentoMisto'] = false;
    }

    if (next['rotasLotes'] == true &&
        next['estoqueVirgem'] != true &&
        next['rebolo'] != true) {
      return CompanyFeatureToggleResult(
        flags: before,
        deducedPreset: deducePreset(before),
        validationError:
            'Com "Rotas e Lotes" ativo, mantenha pelo menos Estoque Virgem ou Rebolo habilitado.',
      );
    }

    final changed = <String>[];
    for (final def in catalog) {
      if (def.key != key && before[def.key] != next[def.key]) {
        changed.add(def.key);
      }
    }

    return CompanyFeatureToggleResult(
      flags: next,
      deducedPreset: deducePreset(next),
      autoChangedKeys: changed,
    );
  }
}

/// Regime operacional e financeiro da empresa (Etapa 69/70 — Multi-Regime Diário vs Mensal,
/// foto opcional de comprovante, trava de preço mínimo + PIN, assinatura de vale, PDFs 365 dias).
/// Todas as chaves assumem fallback seguro para o modelo padrão (Hiper Photos / Diário).
@immutable
class CompanyOperationalRegime {
  final String closingMode; // DAILY | MONTHLY
  final int closingCycleDay; // 1..28 ou 0 (último dia do mês)
  final bool requireSaleReceiptPhoto;
  final bool minBookSalePriceEnabled;
  final int? minBookSalePriceCents;
  final bool requireAdvanceSignature;
  final bool autoDeductAdvancesOnClosing;
  final bool showMonthlyExtractToStaff;
  final bool enableBaseSalaryField;

  const CompanyOperationalRegime({
    this.closingMode = 'DAILY',
    this.closingCycleDay = 1,
    this.requireSaleReceiptPhoto = true,
    this.minBookSalePriceEnabled = false,
    this.minBookSalePriceCents,
    this.requireAdvanceSignature = false,
    this.autoDeductAdvancesOnClosing = false,
    this.showMonthlyExtractToStaff = true,
    this.enableBaseSalaryField = false,
  });

  factory CompanyOperationalRegime.defaults() => const CompanyOperationalRegime();

  factory CompanyOperationalRegime.foxDefaults() => const CompanyOperationalRegime(
        closingMode: 'MONTHLY',
        closingCycleDay: 1,
        requireSaleReceiptPhoto: false,
        minBookSalePriceEnabled: true,
        minBookSalePriceCents: 30000,
        requireAdvanceSignature: true,
        autoDeductAdvancesOnClosing: true,
        showMonthlyExtractToStaff: true,
        enableBaseSalaryField: false,
      );

  factory CompanyOperationalRegime.fromJson(Map<String, dynamic>? json) {
    if (json == null) return CompanyOperationalRegime.defaults();
    final rawMode = (json['closingMode'] ?? 'DAILY').toString().trim().toUpperCase();
    final mode = rawMode == 'MONTHLY' ? 'MONTHLY' : 'DAILY';
    final rawDay = int.tryParse((json['closingCycleDay'] ?? 1).toString()) ?? 1;
    final day = (rawDay >= 0 && rawDay <= 28) ? rawDay : 1;
    final rawMinCents = json['minBookSalePriceCents'];
    final minCents = rawMinCents == null
        ? null
        : int.tryParse(rawMinCents.toString());

    return CompanyOperationalRegime(
      closingMode: mode,
      closingCycleDay: day,
      requireSaleReceiptPhoto: json['requireSaleReceiptPhoto'] != false,
      minBookSalePriceEnabled: json['minBookSalePriceEnabled'] == true,
      minBookSalePriceCents: (minCents != null && minCents > 0) ? minCents : null,
      requireAdvanceSignature: json['requireAdvanceSignature'] == true,
      autoDeductAdvancesOnClosing: json['autoDeductAdvancesOnClosing'] == true,
      showMonthlyExtractToStaff: json['showMonthlyExtractToStaff'] != false,
      enableBaseSalaryField: json['enableBaseSalaryField'] == true,
    );
  }

  bool get isMonthly => closingMode == 'MONTHLY';
  double? get minBookSalePriceReais =>
      minBookSalePriceCents != null ? minBookSalePriceCents! / 100.0 : null;

  String get cycleDayLabelPtBr =>
      closingCycleDay == 0 ? 'Último dia do mês' : 'Dia $closingCycleDay';

  Map<String, dynamic> toJson() => {
        'closingMode': closingMode,
        'closingCycleDay': closingCycleDay,
        'requireSaleReceiptPhoto': requireSaleReceiptPhoto,
        'minBookSalePriceEnabled': minBookSalePriceEnabled,
        'minBookSalePriceCents': minBookSalePriceCents,
        'requireAdvanceSignature': requireAdvanceSignature,
        'autoDeductAdvancesOnClosing': autoDeductAdvancesOnClosing,
        'showMonthlyExtractToStaff': showMonthlyExtractToStaff,
        'enableBaseSalaryField': enableBaseSalaryField,
      };

  CompanyOperationalRegime copyWith({
    String? closingMode,
    int? closingCycleDay,
    bool? requireSaleReceiptPhoto,
    bool? minBookSalePriceEnabled,
    int? minBookSalePriceCents,
    bool clearMinBookSalePriceCents = false,
    bool? requireAdvanceSignature,
    bool? autoDeductAdvancesOnClosing,
    bool? showMonthlyExtractToStaff,
    bool? enableBaseSalaryField,
  }) {
    return CompanyOperationalRegime(
      closingMode: closingMode ?? this.closingMode,
      closingCycleDay: closingCycleDay ?? this.closingCycleDay,
      requireSaleReceiptPhoto:
          requireSaleReceiptPhoto ?? this.requireSaleReceiptPhoto,
      minBookSalePriceEnabled:
          minBookSalePriceEnabled ?? this.minBookSalePriceEnabled,
      minBookSalePriceCents: clearMinBookSalePriceCents
          ? null
          : (minBookSalePriceCents ?? this.minBookSalePriceCents),
      requireAdvanceSignature:
          requireAdvanceSignature ?? this.requireAdvanceSignature,
      autoDeductAdvancesOnClosing:
          autoDeductAdvancesOnClosing ?? this.autoDeductAdvancesOnClosing,
      showMonthlyExtractToStaff:
          showMonthlyExtractToStaff ?? this.showMonthlyExtractToStaff,
      enableBaseSalaryField:
          enableBaseSalaryField ?? this.enableBaseSalaryField,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CompanyOperationalRegime &&
        other.closingMode == closingMode &&
        other.closingCycleDay == closingCycleDay &&
        other.requireSaleReceiptPhoto == requireSaleReceiptPhoto &&
        other.minBookSalePriceEnabled == minBookSalePriceEnabled &&
        other.minBookSalePriceCents == minBookSalePriceCents &&
        other.requireAdvanceSignature == requireAdvanceSignature &&
        other.autoDeductAdvancesOnClosing == autoDeductAdvancesOnClosing &&
        other.showMonthlyExtractToStaff == showMonthlyExtractToStaff &&
        other.enableBaseSalaryField == enableBaseSalaryField;
  }

  @override
  int get hashCode => Object.hash(
        closingMode,
        closingCycleDay,
        requireSaleReceiptPhoto,
        minBookSalePriceEnabled,
        minBookSalePriceCents,
        requireAdvanceSignature,
        autoDeductAdvancesOnClosing,
        showMonthlyExtractToStaff,
        enableBaseSalaryField,
      );
}
