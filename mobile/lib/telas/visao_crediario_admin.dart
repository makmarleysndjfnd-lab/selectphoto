import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../servicos/servico_api.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';
import 'tela_integracoes_empresa.dart';

class VisaoCrediarioAdmin extends StatefulWidget {
  final String? initialStatusFilter;
  const VisaoCrediarioAdmin({super.key, this.initialStatusFilter});

  @override
  State<VisaoCrediarioAdmin> createState() => _VisaoCrediarioAdminState();
}

class _VisaoCrediarioAdminState extends State<VisaoCrediarioAdmin> with SingleTickerProviderStateMixin {
  final ApiService _api = ApiService();
  final TextEditingController _searchController = TextEditingController();

  late TabController _tabController;

  bool _isLoading = true;
  String? _errorMessage;

  Map<String, dynamic> _overview = {};
  List<dynamic> _agreements = [];
  List<dynamic> _sellersSummary = [];
  Map<String, dynamic>? _selectedSellerPortfolio;
  Map<String, dynamic>? _asaasConfig;
  List<dynamic> _asaasDuplicateAlerts = [];
  Map<String, dynamic> _whatsappTemplates = {};

  // Fechamentos Mensais (10%)
  Map<String, dynamic>? _closingConfig;
  List<dynamic> _monthlyClosings = [];
  List<dynamic> _monthlySellersSummary = [];
  bool _isLoadingMonthlyClosings = false;
  String _selectedClosingCompetence = 'ALL';
  String? _selectedClosingSellerId;
  String _selectedClosingStatus = 'ALL';

  // Serasa (Etapa 5 - Sandbox Estrito & Conformidade STJ)
  bool _isLoadingSerasa = false;
  String? _serasaErrorMessage;
  String _selectedSerasaStatus = 'ALL';
  Map<String, dynamic> _serasaCounts = {};
  List<dynamic> _serasaItems = [];
  String _serasaSumula359Note = '';
  String _serasaSumula548Note = '';

  String _selectedStatus = 'ALL';
  String? _selectedSellerId;
  String _periodType = 'DUE_DATE';
  DateTimeRange? _selectedDateRange;

  DateTime? get _effectiveEndDate => _selectedDateRange == null
      ? null
      : DateTime(
          _selectedDateRange!.end.year,
          _selectedDateRange!.end.month,
          _selectedDateRange!.end.day,
          23,
          59,
          59,
          999,
        );

  final currencyFormat = NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');
  final dateFormat = DateFormat('dd/MM/yyyy');

  @override
  void initState() {
    super.initState();
    if (widget.initialStatusFilter != null &&
        widget.initialStatusFilter!.isNotEmpty) {
      _selectedStatus = widget.initialStatusFilter!;
    }
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        final f = CompanyFeaturesProvider.instance.current;
        if (_tabController.index == 1 && f.comissoes) {
          _loadMonthlyClosings();
        } else if (_tabController.index == 2 && f.serasa) {
          _loadSerasaAgreements();
        }
      }
    });
    _loadAll();
  }

  @override
  void didUpdateWidget(covariant VisaoCrediarioAdmin oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialStatusFilter != oldWidget.initialStatusFilter &&
        widget.initialStatusFilter != null &&
        widget.initialStatusFilter!.isNotEmpty &&
        _selectedStatus != widget.initialStatusFilter) {
      setState(() => _selectedStatus = widget.initialStatusFilter!);
      _loadAll();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final overviewFuture = _api.getCreditOverview(
        sellerId: _selectedSellerId,
        startDate: _selectedDateRange?.start.toIso8601String(),
        endDate: _effectiveEndDate?.toIso8601String(),
      );
      final agreementsFuture = _api.getCreditAgreements(
        search: _searchController.text.trim(),
        status: _selectedStatus == 'ALL' ? null : _selectedStatus,
        sellerId: _selectedSellerId,
        startDate: _selectedDateRange?.start.toIso8601String(),
        endDate: _effectiveEndDate?.toIso8601String(),
      );
      final sellersSummaryFuture = _api.getSellersCreditSummary(
        startDate: _selectedDateRange?.start.toIso8601String(),
        endDate: _effectiveEndDate?.toIso8601String(),
        context: 'CONTRACTS',
      );
      final features = CompanyFeaturesProvider.instance.current;
      final asaasConfigFuture = features.boletosAsaas
          ? _api.getAsaasConfig().catchError((_) => <String, dynamic>{})
          : Future.value(<String, dynamic>{});
      final asaasAlertsFuture = features.boletosAsaas
          ? _api.getAsaasDuplicateAlerts(status: 'PENDING').catchError((_) => <dynamic>[])
          : Future.value(<dynamic>[]);
      final sellerPortfolioFuture = _selectedSellerId != null
          ? _api.getSellerCreditPortfolio(sellerId: _selectedSellerId)
          : Future.value(<String, dynamic>{});
      final closingConfigFuture = features.comissoes
          ? _api.getCreditClosingConfig().catchError((_) => <String, dynamic>{})
          : Future.value(<String, dynamic>{});
      final whatsappTplFuture = _api
          .getCompanyWhatsAppTemplates()
          .catchError((_) => <String, dynamic>{});

      final results = await Future.wait([
        overviewFuture,
        agreementsFuture,
        sellersSummaryFuture,
        asaasConfigFuture,
        asaasAlertsFuture,
        sellerPortfolioFuture,
        closingConfigFuture,
        whatsappTplFuture,
      ]);

      if (mounted) {
        setState(() {
          _overview = results[0] as Map<String, dynamic>;
          _agreements = results[1] as List<dynamic>;
          _sellersSummary = results[2] as List<dynamic>;
          _asaasConfig = results[3] as Map<String, dynamic>;
          _asaasDuplicateAlerts = results[4] as List<dynamic>;
          _selectedSellerPortfolio = results[5] as Map<String, dynamic>;
          final cfg = results[6] as Map<String, dynamic>;
          if (cfg.isNotEmpty) {
            _closingConfig = cfg;
          }
          final waTpl = results[7] as Map<String, dynamic>;
          if (waTpl.isNotEmpty) {
            _whatsappTemplates = waTpl;
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadMonthlyClosings() async {
    setState(() {
      _isLoadingMonthlyClosings = true;
    });

    try {
      final compParam = _selectedClosingCompetence == 'ALL' ? 'ALL' : _selectedClosingCompetence;

      // 1. Carrega as opções válidas de vendedores para a competência escolhida antes de consultar os fechamentos
      final sellers = await _api.getSellersCreditSummary(
        competence: compParam,
        context: 'MONTHLY_CLOSING',
      );

      // 2. Valida se o vendedor selecionado ainda é compatível com esta competência
      String? effectiveSellerId = (_selectedClosingSellerId == null || _selectedClosingSellerId == 'ALL' || _selectedClosingSellerId!.isEmpty)
          ? null
          : _selectedClosingSellerId;

      if (effectiveSellerId != null) {
        final exists = sellers.any(
          (s) => (s['sellerId'] ?? s['id'])?.toString() == effectiveSellerId,
        );
        if (!exists) {
          effectiveSellerId = null;
        }
      }

      // 3. Consulta os fechamentos com o filtro de vendedor alinhado (se limpou, traz todos da competência)
      final closings = await _api.getMonthlyCreditClosings(
        competence: _selectedClosingCompetence == 'ALL' ? null : _selectedClosingCompetence,
        sellerId: effectiveSellerId,
        status: _selectedClosingStatus == 'ALL' ? null : _selectedClosingStatus,
      );

      if (mounted) {
        setState(() {
          _monthlySellersSummary = sellers;
          _selectedClosingSellerId = effectiveSellerId;
          _monthlyClosings = closings;
          _isLoadingMonthlyClosings = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingMonthlyClosings = false;
        });
      }
    }
  }

  List<String> _getCompetenceOptions() {
    final list = <String>['ALL'];
    final now = DateTime.now();
    for (int i = 0; i < 12; i++) {
      final d = DateTime(now.year, now.month - i, 1);
      final comp = '${d.year}-${d.month.toString().padLeft(2, '0')}';
      list.add(comp);
    }
    return list;
  }

  Future<void> _refresh() async {
    await Future.wait([
      _loadAll(),
      _loadMonthlyClosings(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0714), // Dark purple theme
      appBar: AppBar(
        backgroundColor: const Color(0xFF160D24),
        elevation: 0,
        title: Row(
          children: const [
            Icon(Icons.credit_score_rounded, color: Color(0xFFA855F7), size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Crediário e Cobranças',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        actions: [
          // Modo Asaas
          InkWell(
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const TelaIntegracoesEmpresa()),
              );
              _refresh();
            },
            borderRadius: BorderRadius.circular(16),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (_asaasConfig?['mode'] == 'PRODUCTION')
                    ? const Color(0xFF10B981).withOpacity(0.2)
                    : ((_asaasConfig?['mode'] == 'SANDBOX')
                        ? Colors.amber.withOpacity(0.2)
                        : Colors.white12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (_asaasConfig?['mode'] == 'PRODUCTION')
                      ? const Color(0xFF10B981)
                      : ((_asaasConfig?['mode'] == 'SANDBOX') ? Colors.amber : Colors.white30),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.account_balance_rounded,
                    size: 13,
                    color: (_asaasConfig?['mode'] == 'PRODUCTION')
                        ? const Color(0xFF10B981)
                        : ((_asaasConfig?['mode'] == 'SANDBOX') ? Colors.amber : Colors.white70),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _asaasConfig?['mode'] ?? 'DISABLED',
                    style: TextStyle(
                      color: (_asaasConfig?['mode'] == 'PRODUCTION')
                          ? const Color(0xFF10B981)
                          : ((_asaasConfig?['mode'] == 'SANDBOX') ? Colors.amber : Colors.white70),
                      fontWeight: FontWeight.bold,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Alertas de duplicidade Asaas
          if (_asaasDuplicateAlerts.isNotEmpty)
            Stack(
              alignment: Alignment.center,
              children: [
                IconButton(
                  icon: const Icon(Icons.notifications_active_rounded, color: Colors.amberAccent),
                  tooltip: 'Alertas de Duplicidade Asaas',
                  onPressed: _showAsaasDuplicateAlertsDialog,
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${_asaasDuplicateAlerts.length}',
                      style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFFA855F7)),
            tooltip: 'Atualizar',
            onPressed: _refresh,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          indicatorColor: const Color(0xFFA855F7),
          indicatorWeight: 3,
          labelColor: const Color(0xFFA855F7),
          unselectedLabelColor: Colors.white60,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          tabs: const [
            Tab(
              icon: Icon(Icons.receipt_long_rounded, size: 20),
              text: 'Contratos',
            ),
            Tab(
              icon: Icon(Icons.event_repeat_rounded, size: 20),
              text: 'Fechamento Mensal (10%)',
            ),
            Tab(
              icon: Icon(Icons.gavel_rounded, size: 20),
              text: 'Serasa (STJ)',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          RefreshIndicator(
            color: const Color(0xFFA855F7),
            backgroundColor: const Color(0xFF160D24),
            onRefresh: _refresh,
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: Color(0xFFA855F7)),
                  )
                : _errorMessage != null
                    ? _buildErrorView()
                    : SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildKpiSection(),
                            const SizedBox(height: 16),
                            _buildClosingDatesConfigCard(),
                            const SizedBox(height: 16),
                            _buildInadimplenciaBanner(),
                            const SizedBox(height: 20),
                            _buildFilterSection(),
                            const SizedBox(height: 16),
                            _buildAgreementsList(),
                          ],
                        ),
                      ),
          ),
          CompanyFeaturesProvider.instance.current.comissoes
              ? _buildMonthlyClosingsTab()
              : _buildDisabledModulePlaceholder(
                  'Fechamento Mensal de Comissões',
                  'O módulo de Comissões de Equipe está desabilitado no plano desta empresa.',
                ),
          CompanyFeaturesProvider.instance.current.serasa
              ? _buildSerasaTab()
              : _buildDisabledModulePlaceholder(
                  'Negativação Serasa (STJ)',
                  'O módulo Serasa está desabilitado no plano desta empresa.',
                ),
        ],
      ),
    );
  }

  Widget _buildDisabledModulePlaceholder(String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF160D24),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF2D1B4E)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded,
                  color: Color(0xFFA855F7), size: 38),
              const SizedBox(height: 10),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 48),
            const SizedBox(height: 12),
            Text(
              'Erro ao carregar dados do crediário:\n$_errorMessage',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Tentar novamente'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiSection() {
    final remaining = (_overview['totalRemainingPrincipal'] as num?)?.toDouble() ?? 0.0;
    final overdue = (_overview['totalOverduePrincipal'] as num?)?.toDouble() ?? 0.0;
    final overdueCount = (_overview['overdueInstallmentsCount'] as num?)?.toInt() ?? 0;
    final received = (_overview['periodReceived'] as num?)?.toDouble() ?? 0.0;
    final commissions = (_overview['pendingCommissions'] as num?)?.toDouble() ?? 0.0;

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _buildKpiCard(
                title: 'Carteira Ativa',
                subtitle: 'Total a Receber',
                value: currencyFormat.format(remaining),
                icon: Icons.account_balance_wallet_rounded,
                accentColor: const Color(0xFFA855F7),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildKpiCard(
                title: 'Principal Vencido',
                subtitle: '$overdueCount parcela(s) vencida(s)',
                value: currencyFormat.format(overdue),
                icon: Icons.warning_amber_rounded,
                accentColor: overdue > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _buildKpiCard(
                title: 'Recebido no Período',
                subtitle: 'Baixas confirmadas',
                value: currencyFormat.format(received),
                icon: Icons.check_circle_outline_rounded,
                accentColor: const Color(0xFF10B981),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildKpiCard(
                title: 'Comissões Pendentes',
                subtitle: 'Liberadas para vendedores',
                value: currencyFormat.format(commissions),
                icon: Icons.monetization_on_outlined,
                accentColor: const Color(0xFFF59E0B),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String subtitle,
    required String value,
    required IconData icon,
    required Color accentColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2A1B3D), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(icon, color: accentColor, size: 18),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              color: accentColor,
              fontSize: 16,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: Colors.white.withOpacity(0.45),
              fontSize: 10,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildInadimplenciaBanner() {
    final rate = (_overview['delinquencyRate'] as num?)?.toDouble() ?? 0.0;
    final formula = _overview['delinquencyFormula']?.toString() ??
        'Taxa de Inadimplência = (Principal Vencido / Saldo a Receber) * 100';

    final isHigh = rate >= 15.0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isHigh ? const Color(0xFFEF4444).withOpacity(0.12) : const Color(0xFF2A1B3D).withOpacity(0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isHigh ? const Color(0xFFEF4444).withOpacity(0.6) : const Color(0xFFA855F7).withOpacity(0.3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isHigh ? Icons.crisis_alert_rounded : Icons.info_outline_rounded,
            color: isHigh ? const Color(0xFFEF4444) : const Color(0xFFA855F7),
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Taxa de Inadimplência',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      '${rate.toStringAsFixed(1)}%',
                      style: TextStyle(
                        color: isHigh ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  formula,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Busca
        TextField(
          controller: _searchController,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Buscar por cliente, CPF, cidade ou vendedor...',
            hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFA855F7), size: 18),
            suffixIcon: _searchController.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, color: Colors.white38, size: 16),
                    onPressed: () {
                      _searchController.clear();
                      _loadAll();
                    },
                  )
                : null,
            filled: true,
            fillColor: const Color(0xFF160D24),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFF2A1B3D)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFA855F7)),
            ),
          ),
          onSubmitted: (_) => _loadAll(),
        ),
        const SizedBox(height: 14),

        // Cards de Vendedores (Abaixo da busca: "Todos" + cards de cada vendedor)
        _buildSellerCardsSection(),
        const SizedBox(height: 14),

        // Filtro de Período
        _buildPeriodFilterSection(),
        const SizedBox(height: 14),

        // Se vendedor estiver selecionado: Painel de Comissões do Vendedor
        if (_selectedSellerId != null) ...[
          _buildSellerCommissionsPanel(),
          const SizedBox(height: 14),
        ],

        // Status chips e atalhos rápidos
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildFilterChip('Todos', 'ALL'),
              const SizedBox(width: 8),
              _buildFilterChip('Vence Hoje', 'DUE_TODAY'),
              const SizedBox(width: 8),
              _buildFilterChip('Vencidas', 'OVERDUE'),
              const SizedBox(width: 8),
              _buildFilterChip('Em Aberto / Em dia', 'ACTIVE'),
              const SizedBox(width: 8),
              _buildFilterChip('Quitados', 'SETTLED'),
              const SizedBox(width: 8),
              _buildFilterChip('Renegociados', 'RENEGOTIATED'),
              const SizedBox(width: 8),
              ActionChip(
                avatar: const Icon(Icons.event_repeat_rounded, size: 14, color: Color(0xFFF59E0B)),
                label: const Text('Fechadas a Repassar'),
                backgroundColor: const Color(0xFFF59E0B).withOpacity(0.15),
                side: const BorderSide(color: Color(0xFFF59E0B)),
                labelStyle: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontWeight: FontWeight.bold),
                onPressed: () {
                  _tabController.animateTo(1);
                  setState(() {
                    _selectedClosingStatus = 'CLOSED';
                  });
                  _loadMonthlyClosings();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSellerCardsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Carteiras por Vendedor',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (_selectedSellerId != null)
              GestureDetector(
                onTap: () {
                  setState(() => _selectedSellerId = null);
                  _loadAll();
                },
                child: const Text(
                  'Limpar filtro de vendedor',
                  style: TextStyle(color: Color(0xFFA855F7), fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_sellersSummary.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF160D24),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: const Row(
              children: [
                Icon(Icons.person_off_rounded, color: Colors.white38, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Nenhum vendedor com venda de crediário confirmada no período selecionado.',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: 128,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                // Card "Todos"
                _buildSellerCard(
                  sellerId: null,
                  sellerName: 'Todos os Vendedores',
                  remaining: (_overview['totalRemainingPrincipal'] as num?)?.toDouble() ?? 0.0,
                  overdue: (_overview['totalOverduePrincipal'] as num?)?.toDouble() ?? 0.0,
                  commission: (_overview['pendingCommissions'] as num?)?.toDouble() ?? 0.0,
                  isActive: true,
                  isSelected: _selectedSellerId == null,
                ),
                const SizedBox(width: 10),
                // Cards individuais
                ..._sellersSummary.map((s) {
                  final sid = s['sellerId']?.toString() ?? '';
                  final name = s['sellerName']?.toString() ?? 'Vendedor';
                  final remaining = (s['totalRemainingPrincipal'] as num?)?.toDouble() ?? 0.0;
                  final overdue = (s['totalOverduePrincipal'] as num?)?.toDouble() ?? 0.0;
                  final comm = (s['netCommissionPayable'] as num?)?.toDouble() ?? 0.0;
                  final isActive = s['isActive'] != false;
                  final isBlocked = s['sellerBlocked'] == true;
                  final isSelected = _selectedSellerId == sid;

                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _buildSellerCard(
                      sellerId: sid,
                      sellerName: name,
                      remaining: remaining,
                      overdue: overdue,
                      commission: comm,
                      isActive: isActive,
                      isBlocked: isBlocked,
                      isSelected: isSelected,
                    ),
                  );
                }),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSellerCard({
    required String? sellerId,
    required String sellerName,
    required double remaining,
    required double overdue,
    required double commission,
    required bool isActive,
    bool isBlocked = false,
    required bool isSelected,
  }) {
    return InkWell(
      onTap: () {
        setState(() => _selectedSellerId = sellerId);
        _loadAll();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 196,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFA855F7).withOpacity(0.18) : const Color(0xFF160D24),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isBlocked
                ? const Color(0xFFEF4444).withOpacity(0.7)
                : (isSelected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D)),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    sellerName,
                    style: TextStyle(
                      color: isSelected ? const Color(0xFFA855F7) : Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (isBlocked)
                  Container(
                    margin: const EdgeInsets.only(left: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withOpacity(0.22),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Bloqueado',
                      style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 8, fontWeight: FontWeight.bold),
                    ),
                  )
                else if (!isActive)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.red.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text('Inativo', style: TextStyle(color: Colors.redAccent, fontSize: 8)),
                  ),
              ],
            ),
            if (isBlocked && sellerId != null) ...[
              InkWell(
                onTap: () => _showUnblockSellerDialog(sellerId, sellerName),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFA855F7).withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.6)),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_open_rounded, size: 10, color: Color(0xFFE9D5FF)),
                      SizedBox(width: 4),
                      Text(
                        'Desbloquear Vendedor',
                        style: TextStyle(color: Color(0xFFE9D5FF), fontSize: 9, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('A Receber:', style: TextStyle(color: Colors.white38, fontSize: 9)),
                    Text(currencyFormat.format(remaining),
                        style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.bold)),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Vencido:', style: TextStyle(color: Colors.white38, fontSize: 9)),
                    Text(currencyFormat.format(overdue),
                        style: TextStyle(
                            color: overdue > 0 ? const Color(0xFFEF4444) : Colors.white70,
                            fontSize: 10,
                            fontWeight: overdue > 0 ? FontWeight.bold : FontWeight.normal)),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Flexible(child: Text('Comissão Lib.:', style: TextStyle(color: Colors.white38, fontSize: 9), overflow: TextOverflow.ellipsis)),
                    Flexible(child: Text(currencyFormat.format(commission),
                        style: const TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriodFilterSection() {
    String periodLabel = 'Todo o Histórico';
    if (_selectedDateRange != null) {
      periodLabel = '${dateFormat.format(_selectedDateRange!.start)} até ${dateFormat.format(_selectedDateRange!.end)}';
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2A1B3D)),
      ),
      child: Row(
        children: [
          const Icon(Icons.date_range_rounded, color: Color(0xFFA855F7), size: 18),
          const SizedBox(width: 8),
          DropdownButton<String>(
            value: _periodType,
            dropdownColor: const Color(0xFF160D24),
            underline: const SizedBox(),
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
            items: const [
              DropdownMenuItem(value: 'DUE_DATE', child: Text('Vencimento')),
              DropdownMenuItem(value: 'PAYMENT_DATE', child: Text('Recebimento')),
              DropdownMenuItem(value: 'COMMISSION_DATE', child: Text('Comissão')),
            ],
            onChanged: (val) {
              if (val != null) {
                setState(() => _periodType = val);
                _loadAll();
              }
            },
          ),
          const SizedBox(width: 8),
          Expanded(
            child: InkWell(
              onTap: () async {
                final picked = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2023),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                  initialDateRange: _selectedDateRange,
                  builder: (context, child) => Theme(
                    data: ThemeData.dark().copyWith(
                      colorScheme: const ColorScheme.dark(
                        primary: Color(0xFFA855F7),
                        surface: Color(0xFF160D24),
                      ),
                    ),
                    child: child!,
                  ),
                );
                if (picked != null) {
                  setState(() => _selectedDateRange = picked);
                  _loadAll();
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  periodLabel,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          if (_selectedDateRange != null)
            IconButton(
              icon: const Icon(Icons.clear, color: Colors.white54, size: 16),
              onPressed: () {
                setState(() => _selectedDateRange = null);
                _loadAll();
              },
            ),
        ],
      ),
    );
  }

  Widget _buildSellerCommissionsPanel() {
    final portfolio = _selectedSellerPortfolio ?? {};
    final prev = (portfolio['pendingCommissionsTotal'] as num?)?.toDouble() ?? 0.0;
    final lib = (portfolio['releasedCommissionsTotal'] as num?)?.toDouble() ?? 0.0;
    final pag = (portfolio['paidCommissionsTotal'] as num?)?.toDouble() ?? 0.0;
    final adj = (portfolio['pendingAdjustmentsTotal'] as num?)?.toDouble() ?? 0.0;
    final net = (portfolio['netCommissionPayable'] as num?)?.toDouble() ?? 0.0;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF10B981).withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: const [
                  Icon(Icons.monetization_on_rounded, color: Color(0xFF10B981), size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Gestão de Comissões do Vendedor',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event_repeat_rounded, size: 13, color: Color(0xFFA855F7)),
                    label: const Text('Fechamentos 10%', style: TextStyle(color: Color(0xFFA855F7), fontSize: 11)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFA855F7)),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ),
                    onPressed: () {
                      _tabController.animateTo(1);
                      setState(() {
                        _selectedClosingSellerId = _selectedSellerId;
                      });
                      _loadMonthlyClosings();
                    },
                  ),
                  if (net > 0) ...[
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.check_circle_rounded, size: 14),
                      label: const Text('Pagar Entrada', style: TextStyle(fontSize: 11)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      ),
                      onPressed: _showPayCommissionsDialog,
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildCommissionStatBox('Prevista', currencyFormat.format(prev), Colors.white54),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildCommissionStatBox('Liberada', currencyFormat.format(lib), const Color(0xFF10B981)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildCommissionStatBox('Paga', currencyFormat.format(pag), const Color(0xFF38BDF8)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildCommissionStatBox('Compensada (Estorno)', currencyFormat.format(adj), const Color(0xFFEF4444)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.3),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Saldo Líquido a Repassar:', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
                Text(currencyFormat.format(net),
                    style: const TextStyle(color: Color(0xFF10B981), fontSize: 13, fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommissionStatBox(String title, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          Text(title, style: const TextStyle(color: Colors.white38, fontSize: 9), textAlign: TextAlign.center, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String statusKey) {
    final isSelected = _selectedStatus == statusKey;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (val) {
        if (val) {
          setState(() => _selectedStatus = statusKey);
          _loadAll();
        }
      },
      selectedColor: const Color(0xFFA855F7).withOpacity(0.3),
      backgroundColor: const Color(0xFF160D24),
      side: BorderSide(
        color: isSelected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D),
      ),
      labelStyle: TextStyle(
        color: isSelected ? const Color(0xFFA855F7) : Colors.white70,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 11,
      ),
    );
  }

  Widget _buildAgreementsList() {
    if (_agreements.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        alignment: Alignment.center,
        child: Column(
          children: [
            const Icon(Icons.receipt_long_outlined, color: Colors.white24, size: 48),
            const SizedBox(height: 12),
            const Text(
              'Nenhum contrato de crediário encontrado com os filtros atuais.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _agreements.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final agreement = _agreements[index] as Map<String, dynamic>;
        return _buildAgreementCard(agreement);
      },
    );
  }

  Widget _buildAgreementCard(Map<String, dynamic> a) {
    final id = a['id']?.toString() ?? '';
    final buyerName = a['buyerName']?.toString() ?? 'Cliente';
    final buyerCpf = a['buyerCpf']?.toString() ?? '---';
    final city = a['city']?.toString() ?? '';
    final sellerName = a['sellerName']?.toString() ?? 'Vendedor';
    final remaining = (a['remainingPrincipal'] as num?)?.toDouble() ?? 0.0;
    final total = (a['totalSale'] as num?)?.toDouble() ?? 0.0;
    final downPayment = (a['downPayment'] as num?)?.toDouble() ?? 0.0;
    final installmentsCount = a['installmentsCount'] ?? 1;
    final overdueCount = (a['overdueCount'] as num?)?.toInt() ?? 0;
    final status = a['status']?.toString() ?? 'ACTIVE';

    final bool isOverdue = overdueCount > 0;
    final bool isSettled = status == 'SETTLED' || remaining == 0;
    final bool isRenegotiated = status == 'RENEGOTIATED';

    Color statusColor = const Color(0xFFA855F7);
    String statusLabel = 'EM DIA';
    if (isSettled) {
      statusColor = const Color(0xFF10B981);
      statusLabel = 'QUITADO';
    } else if (isOverdue) {
      statusColor = const Color(0xFFEF4444);
      statusLabel = '$overdueCount VENCIDA(S)';
    } else if (isRenegotiated) {
      statusColor = const Color(0xFFF59E0B);
      statusLabel = 'RENEGOCIADO';
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOverdue ? const Color(0xFFEF4444).withOpacity(0.5) : const Color(0xFF2A1B3D),
          width: isOverdue ? 1.5 : 1.0,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openAgreementDetailsModal(id),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            buyerName,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'CPF: $buyerCpf · $city',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.6),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: statusColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: statusColor.withOpacity(0.6)),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          color: statusColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(color: Color(0xFF2A1B3D), height: 1),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total da Venda',
                          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 10),
                        ),
                        Text(
                          currencyFormat.format(total),
                          style: const TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Entrada',
                          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 10),
                        ),
                        Text(
                          currencyFormat.format(downPayment),
                          style: const TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Saldo em Aberto',
                          style: TextStyle(color: Colors.white.withOpacity(0.4), fontSize: 10),
                        ),
                        Text(
                          currencyFormat.format(remaining),
                          style: TextStyle(
                            color: remaining > 0 ? const Color(0xFFA855F7) : const Color(0xFF10B981),
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.person_outline, size: 14, color: Color(0xFFA855F7)),
                        const SizedBox(width: 4),
                        Text(
                          'Vendedor: $sellerName',
                          style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 11),
                        ),
                      ],
                    ),
                    Text(
                      '$installmentsCount parcelas',
                      style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(color: Color(0xFF2A1B3D), height: 1),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (remaining > 0)
                      InkWell(
                        onTap: () => _showWhatsAppReviewDialog(a),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF25D366).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF25D366).withOpacity(0.4)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Icon(Icons.chat_bubble_outline_rounded, size: 13, color: Color(0xFF25D366)),
                              SizedBox(width: 5),
                              Text(
                                'WhatsApp Cobrança',
                                style: TextStyle(color: Color(0xFF25D366), fontSize: 11, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      const SizedBox(),
                    TextButton.icon(
                      onPressed: () => _openAgreementDetailsModal(id),
                      icon: const Icon(Icons.visibility_outlined, size: 14, color: Color(0xFFA855F7)),
                      label: const Text('Ver Detalhes', style: TextStyle(color: Color(0xFFA855F7), fontSize: 11)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MODAL DE DETALHES DO CONTRATO
  // ══════════════════════════════════════════════════════════════════════════
  Future<void> _openAgreementDetailsModal(String agreementId) async {
    Future<Map<String, dynamic>> detailsFuture =
        _api.getCreditAgreementDetails(agreementId);
    final Set<String> selectedInstallmentIds = <String>{};

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF160D24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            void reloadAgreement() {
              setModalState(() {
                selectedInstallmentIds.clear();
                detailsFuture = _api.getCreditAgreementDetails(agreementId);
              });
              _refresh();
            }

            return DraggableScrollableSheet(
              initialChildSize: 0.85,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              expand: false,
              builder: (_, scrollController) {
                return FutureBuilder<Map<String, dynamic>>(
                  future: detailsFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(
                        child:
                            CircularProgressIndicator(color: Color(0xFFA855F7)),
                      );
                    }
                    if (snapshot.hasError || !snapshot.hasData) {
                      return Center(
                        child: Text(
                          'Erro ao carregar detalhes: ${snapshot.error}',
                          style: const TextStyle(color: Color(0xFFEF4444)),
                        ),
                      );
                    }

                    final agreement = snapshot.data!;
                    return _buildModalContent(
                      agreement,
                      scrollController,
                      selectedInstallmentIds: selectedInstallmentIds,
                      onSelectionChanged: (nextSet) {
                        setModalState(() {
                          selectedInstallmentIds
                            ..clear()
                            ..addAll(nextSet);
                        });
                      },
                      onReloadAgreement: reloadAgreement,
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildModalContent(
    Map<String, dynamic> a,
    ScrollController scrollController, {
    Set<String>? selectedInstallmentIds,
    ValueChanged<Set<String>>? onSelectionChanged,
    VoidCallback? onReloadAgreement,
  }) {
    final buyerName = a['buyerName']?.toString() ?? 'Cliente';
    final buyerCpf = a['buyerCpf']?.toString() ?? '---';
    final city = a['city']?.toString() ?? '';
    final state = a['state']?.toString() ?? '';
    final street = a['street']?.toString() ?? '';
    final number = a['number']?.toString() ?? '';
    final neighborhood = a['neighborhood']?.toString() ?? '';
    final complement = a['complement']?.toString() ?? '';
    final postalCode = a['postalCode']?.toString() ?? '';
    final buyerPhone = a['buyerPhone']?.toString() ?? '';

    final totalSale = ((a['totalSaleCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
    final downPayment = ((a['downPaymentCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
    final remaining = ((a['remainingPrincipalCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
    final paid = ((a['paidPrincipalCents'] as num?)?.toDouble() ?? 0.0) / 100.0;

    final installments = (a['installments'] as List?) ?? [];
    final payments = (a['payments'] as List?) ?? [];
    final renegotiations = (a['renegotiations'] as List?) ?? [];

    final isSettled = remaining == 0;

    return SingleChildScrollView(
      controller: scrollController,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  buyerName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white70),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Text(
            'CPF: $buyerCpf · Telefone: $buyerPhone',
            style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            'Endereço: $street, $number ${complement.isNotEmpty ? "($complement)" : ""} - $neighborhood, $city - $state ($postalCode)',
            style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 11),
          ),
          const SizedBox(height: 16),

          // Resumo Financeiro
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0D0714),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF2A1B3D)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildModalStat('Total', currencyFormat.format(totalSale), Colors.white),
                _buildModalStat('Entrada', currencyFormat.format(downPayment), const Color(0xFF10B981)),
                _buildModalStat('Amortizado', currencyFormat.format(paid), const Color(0xFF38BDF8)),
                _buildModalStat(
                  'Saldo Devedor',
                  currencyFormat.format(remaining),
                  isSettled ? const Color(0xFF10B981) : const Color(0xFFA855F7),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Ações do Contrato (Registrar Baixa / Renegociar)
          if (!isSettled) ...[
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: const Text('Registrar Baixa'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      _showRegisterPaymentDialog(a);
                    },
                  ),
                ),
                if (CompanyFeaturesProvider.instance.current.renegociacao) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.sync_alt_rounded, size: 18),
                      label: const Text('Renegociar'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFF59E0B),
                        side: const BorderSide(color: Color(0xFFF59E0B)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        _showRenegotiateDialog(a);
                      },
                    ),
                  ),
                ],
              ],
            ),
            if (CompanyFeaturesProvider.instance.current.boletosAsaas) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.account_balance_rounded, size: 18),
                  label: const Text('Emitir Cobranças no Asaas (Carnê/Boleto/Pix)'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF38BDF8),
                    side: const BorderSide(color: Color(0xFF38BDF8)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () => _emitAsaasCharges(a['id']?.toString() ?? ''),
                ),
              ),
            ],
            if (CompanyFeaturesProvider.instance.current.serasa) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.gavel_rounded, size: 18, color: Color(0xFFA855F7)),
                  label: const Text(
                    'Conferência e Negativação Serasa (Sandbox / STJ)',
                    style: TextStyle(color: Color(0xFFA855F7), fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFA855F7)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () {
                    final agId = a['id']?.toString() ?? '';
                    if (agId.isNotEmpty) {
                      _showSerasaControlModal(agId);
                    }
                  },
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18, color: Color(0xFF25D366)),
                label: const Text('Revisar e Enviar Cobrança WhatsApp (sem dados de criança)',
                    style: TextStyle(color: Color(0xFF25D366), fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF25D366)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: () => _showWhatsAppReviewDialog(a),
              ),
            ),
            const SizedBox(height: 20),
          ],

          // Cronograma de Parcelas
          const Text(
            'Cronograma de Parcelas',
            style: TextStyle(
              color: Color(0xFFA855F7),
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 10),
          _buildInstallmentsTableInteractive(
            installments,
            a,
            selectedInstallmentIds: selectedInstallmentIds,
            onSelectionChanged: onSelectionChanged,
            onReloadAgreement: onReloadAgreement,
          ),

          const SizedBox(height: 20),

          // Histórico de Recebimentos
          const Text(
            'Histórico de Recebimentos',
            style: TextStyle(
              color: Color(0xFF10B981),
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 10),
          _buildPaymentsHistory(payments),

          if (renegotiations.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text(
              'Histórico de Renegociações',
              style: TextStyle(
                color: Color(0xFFF59E0B),
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 10),
            _buildRenegotiationsHistory(renegotiations),
          ],
        ],
      ),
    );
  }

  Widget _buildModalStat(String label, String value, Color color) {
    return Column(
      children: [
        Text(label, style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 10)),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 13),
        ),
      ],
    );
  }

  Widget _buildInstallmentsTableInteractive(
    List installments,
    Map<String, dynamic>? agreement, {
    Set<String>? selectedInstallmentIds,
    ValueChanged<Set<String>>? onSelectionChanged,
    VoidCallback? onReloadAgreement,
  }) {
    if (installments.isEmpty) {
      return const Text('Nenhuma parcela cadastrada.',
          style: TextStyle(color: Colors.white54, fontSize: 12));
    }

    final now = DateTime.now();
    final shortDateFmt = DateFormat('dd/MM');
    final activeSelection = selectedInstallmentIds ?? const <String>{};

    final openInstallments = installments
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((inst) {
          final st = inst['status']?.toString() ?? 'PENDING';
          final amt = (inst['amountCents'] as num?)?.toInt() ?? 0;
          final pd = (inst['paidCents'] as num?)?.toInt() ?? 0;
          return st != 'PAID' && st != 'RENEGOTIATED' && (amt - pd) > 0;
        })
        .toList();

    final selectedInstallments = openInstallments
        .where((inst) => activeSelection.contains(inst['id']?.toString() ?? ''))
        .toList();
    final int selectedCount = selectedInstallments.length;
    final int selectedTotalCents = selectedInstallments.fold<int>(
      0,
      (acc, inst) =>
          acc +
          (((inst['amountCents'] as num?)?.toInt() ?? 0) -
                  ((inst['paidCents'] as num?)?.toInt() ?? 0))
              .clamp(0, 999999999),
    );
    final double selectedTotalReais = selectedTotalCents / 100.0;

    void selectFirstN(int count) {
      if (onSelectionChanged == null) return;
      final next = openInstallments
          .take(count)
          .map((i) => i['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
      onSelectionChanged(next);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (agreement != null &&
            openInstallments.isNotEmpty &&
            onSelectionChanged != null) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF0D0714),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selectedCount > 0
                    ? const Color(0xFFA855F7).withOpacity(0.75)
                    : const Color(0xFF2A1B3D),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Seleção múltipla:',
                      style: TextStyle(
                        color: Color(0xFFD8B4FE),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    _buildQuickSelectChip(
                      label: 'Todas abertas (${openInstallments.length})',
                      onTap: () => selectFirstN(openInstallments.length),
                      active: selectedCount == openInstallments.length,
                    ),
                    if (openInstallments.length >= 2)
                      _buildQuickSelectChip(
                        label: '2',
                        onTap: () => selectFirstN(2),
                        active: selectedCount == 2,
                      ),
                    if (openInstallments.length >= 3)
                      _buildQuickSelectChip(
                        label: '3',
                        onTap: () => selectFirstN(3),
                        active: selectedCount == 3,
                      ),
                    if (openInstallments.length >= 5)
                      _buildQuickSelectChip(
                        label: '5',
                        onTap: () => selectFirstN(5),
                        active: selectedCount == 5,
                      ),
                    if (selectedCount > 0)
                      _buildQuickSelectChip(
                        label: 'Limpar',
                        onTap: () => onSelectionChanged(<String>{}),
                        active: false,
                        isClear: true,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        selectedCount > 0
                            ? '$selectedCount selecionadas • ${currencyFormat.format(selectedTotalReais)}'
                            : 'Marque os boletos abaixo para dar baixa em lote',
                        style: TextStyle(
                          color: selectedCount > 0
                              ? Colors.white
                              : Colors.white54,
                          fontSize: 11.5,
                          fontWeight: selectedCount > 0
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (selectedCount > 0)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFA855F7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.done_all_rounded, size: 15),
                        label: Text(
                          'Baixar $selectedCount boleto${selectedCount == 1 ? '' : 's'}',
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.bold),
                        ),
                        onPressed: () => _showBatchPaymentDialog(
                          agreement,
                          selectedInstallments,
                          onSettled: onReloadAgreement ?? _refresh,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0D0714),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF2A1B3D)),
          ),
          child: Column(
            children: installments.map((inst) {
              final instId = inst['id']?.toString() ?? '';
              final number = inst['installmentNumber'];
              final due = DateTime.tryParse(inst['dueDate'] ?? '');
              final dueStr = due != null ? dateFormat.format(due) : '---';
              final amountCents = (inst['amountCents'] as num?)?.toInt() ?? 0;
              final paidCents = (inst['paidCents'] as num?)?.toInt() ?? 0;
              final amount = amountCents / 100.0;
              final paid = paidCents / 100.0;
              final status = inst['status']?.toString() ?? 'PENDING';

              final isPaid = status == 'PAID';
              final isRenegotiated = status == 'RENEGOTIATED';
              final isOpenForPayment =
                  !isPaid && !isRenegotiated && (amountCents - paidCents) > 0;
              final isOverdue =
                  isOpenForPayment && due != null && due.isBefore(now);
              final isChecked =
                  instId.isNotEmpty && activeSelection.contains(instId);

              Color badgeColor = const Color(0xFFA855F7);
              String badgeText = 'PENDENTE';
              if (isPaid) {
                badgeColor = const Color(0xFF10B981);
                badgeText = 'PAGO';
              } else if (isRenegotiated) {
                badgeColor = Colors.white54;
                badgeText = 'RENEGOCIADA';
              } else if (status == 'PARTIAL' || status == 'PARTIALLY_PAID') {
                badgeColor = const Color(0xFFF59E0B);
                badgeText = 'PARCIAL (${currencyFormat.format(paid)})';
              } else if (isOverdue) {
                badgeColor = const Color(0xFFEF4444);
                badgeText = 'VENCIDA';
              }

              final asaasCharge = inst['asaasCharge'] is Map
                  ? Map<String, dynamic>.from(inst['asaasCharge'] as Map)
                  : null;
              final asaasStatus =
                  asaasCharge?['status']?.toString() ?? 'PENDING';
              final invoiceUrl =
                  (asaasCharge?['invoiceUrl'] ?? inst['invoiceUrl'] ?? '')
                      .toString()
                      .trim();
              final bankSlipUrl =
                  (asaasCharge?['bankSlipUrl'] ?? inst['bankSlipUrl'] ?? '')
                      .toString()
                      .trim();
              final chargeUrl =
                  invoiceUrl.isNotEmpty ? invoiceUrl : bankSlipUrl;
              final bool asaasSettled = asaasStatus == 'RECEIVED' ||
                  asaasStatus == 'RECEIVED_IN_CASH' ||
                  asaasStatus == 'CONFIRMED';
              final Color asaasColor = asaasSettled
                  ? const Color(0xFF10B981)
                  : const Color(0xFF38BDF8);

              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                decoration: BoxDecoration(
                  color: isChecked
                      ? const Color(0xFFA855F7).withOpacity(0.1)
                      : Colors.transparent,
                  border: const Border(
                      bottom:
                          BorderSide(color: Color(0xFF2A1B3D), width: 0.5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isOpenForPayment && onSelectionChanged != null)
                              SizedBox(
                                width: 26,
                                height: 24,
                                child: Checkbox(
                                  value: isChecked,
                                  activeColor: const Color(0xFFA855F7),
                                  checkColor: Colors.white,
                                  side: const BorderSide(
                                      color: Color(0xFFA855F7), width: 1.5),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  onChanged: (checked) {
                                    if (instId.isEmpty) return;
                                    final next = Set<String>.from(activeSelection);
                                    if (checked == true) {
                                      next.add(instId);
                                    } else {
                                      next.remove(instId);
                                    }
                                    onSelectionChanged(next);
                                  },
                                ),
                              ),
                            Text(
                              'Parcela $number',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12),
                            ),
                          ],
                        ),
                        Text(
                          'Venc: ${due != null ? shortDateFmt.format(due) : dueStr}',
                          style: TextStyle(
                            color: isOverdue
                                ? const Color(0xFFEF4444)
                                : Colors.white70,
                            fontSize: 12,
                            fontWeight:
                                isOverdue ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        Text(
                          currencyFormat.format(amount),
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 12),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: badgeColor.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                    color: badgeColor.withOpacity(0.5)),
                              ),
                              child: Text(
                                badgeText,
                                style: TextStyle(
                                    color: badgeColor,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            if (!isPaid && agreement != null) ...[
                              const SizedBox(width: 4),
                              IconButton(
                                icon: const Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 14,
                                    color: Color(0xFF25D366)),
                                tooltip: 'Cobrança via WhatsApp',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () =>
                                    _showWhatsAppReviewDialog(agreement, inst),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    if (asaasCharge != null || isOpenForPayment) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (asaasCharge != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: asaasColor.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                    color: asaasColor.withOpacity(0.4)),
                              ),
                              child: Text(
                                'Asaas: $asaasStatus',
                                style: TextStyle(
                                    color: asaasColor,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                          if (asaasCharge != null &&
                              (asaasCharge['bankFeeCents'] as num?) != null &&
                              (asaasCharge['bankFeeCents'] as num) > 0)
                            Text(
                              'Tarifa: ${currencyFormat.format((asaasCharge['bankFeeCents'] as num).toDouble() / 100.0)}',
                              style: const TextStyle(
                                  color: Colors.white38, fontSize: 9),
                            ),
                          if (isOpenForPayment && agreement != null)
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                Navigator.pop(context);
                                _showRegisterPaymentDialog(
                                  agreement,
                                  lockedInstallment:
                                      Map<String, dynamic>.from(inst as Map),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFF10B981).withOpacity(0.18),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: const Color(0xFF10B981)
                                          .withOpacity(0.65)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.check_circle_outline_rounded,
                                        size: 12, color: Color(0xFF10B981)),
                                    SizedBox(width: 4),
                                    Text(
                                      'Baixar',
                                      style: TextStyle(
                                          color: Color(0xFF10B981),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (isOpenForPayment && agreement != null)
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => _showEditInstallmentDialog(
                                agreement,
                                Map<String, dynamic>.from(inst as Map),
                                onSaved: onReloadAgreement ?? _refresh,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFFA855F7).withOpacity(0.16),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: const Color(0xFFA855F7)
                                          .withOpacity(0.6)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.edit_outlined,
                                        size: 12, color: Color(0xFFD8B4FE)),
                                    SizedBox(width: 4),
                                    Text(
                                      'Editar',
                                      style: TextStyle(
                                          color: Color(0xFFD8B4FE),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (chargeUrl.isNotEmpty) ...[
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () async {
                                final uri = Uri.tryParse(chargeUrl);
                                if (uri != null && await canLaunchUrl(uri)) {
                                  await launchUrl(uri,
                                      mode: LaunchMode.externalApplication);
                                } else if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Não foi possível abrir o link do boleto/fatura.'),
                                      backgroundColor: Colors.redAccent,
                                    ),
                                  );
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color:
                                      const Color(0xFF38BDF8).withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: const Color(0xFF38BDF8)
                                          .withOpacity(0.55)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.open_in_new_rounded,
                                        size: 12, color: Color(0xFF38BDF8)),
                                    SizedBox(width: 4),
                                    Text(
                                      'Abrir Boleto/Fatura',
                                      style: TextStyle(
                                          color: Color(0xFF38BDF8),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                Clipboard.setData(
                                    ClipboardData(text: chargeUrl));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'Link do boleto/fatura copiado para a área de transferência!'),
                                    backgroundColor: Color(0xFF10B981),
                                  ),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.06),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.copy_rounded,
                                        size: 12, color: Colors.white70),
                                    SizedBox(width: 4),
                                    Text(
                                      'Copiar Link',
                                      style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (agreement != null)
                              InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onTap: () =>
                                    _showWhatsAppReviewDialog(agreement, inst),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF25D366)
                                        .withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                        color: const Color(0xFF25D366)
                                            .withOpacity(0.5)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.share_rounded,
                                          size: 12, color: Color(0xFF25D366)),
                                      SizedBox(width: 4),
                                      Text(
                                        'WhatsApp c/ Link',
                                        style: TextStyle(
                                            color: Color(0xFF25D366),
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickSelectChip({
    required String label,
    required VoidCallback onTap,
    required bool active,
    bool isClear = false,
  }) {
    final Color borderColor = isClear
        ? Colors.redAccent.withOpacity(0.5)
        : active
            ? const Color(0xFFA855F7)
            : const Color(0xFF2A1B3D);
    final Color bgColor = isClear
        ? Colors.redAccent.withOpacity(0.12)
        : active
            ? const Color(0xFFA855F7).withOpacity(0.28)
            : const Color(0xFF160D24);
    final Color fgColor = isClear
        ? Colors.redAccent
        : active
            ? Colors.white
            : const Color(0xFFD8B4FE);

    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: fgColor,
            fontSize: 10.5,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  void _showBatchPaymentDialog(
    Map<String, dynamic> agreement,
    List<Map<String, dynamic>> selectedInstallments, {
    required VoidCallback onSettled,
  }) {
    if (selectedInstallments.isEmpty) return;

    final int totalCents = selectedInstallments.fold<int>(
      0,
      (acc, i) =>
          acc +
          (((i['amountCents'] as num?)?.toInt() ?? 0) -
                  ((i['paidCents'] as num?)?.toInt() ?? 0))
              .clamp(0, 999999999),
    );
    final double totalReais = totalCents / 100.0;
    final numbersLabel = selectedInstallments
        .map((i) => '#${i['installmentNumber']}')
        .join(', ');
    final openAsaasCount = selectedInstallments.where((i) {
      final chg = i['asaasCharge'];
      if (chg is! Map) return false;
      final st = chg['status']?.toString().toUpperCase() ?? '';
      return st == 'PENDING' || st == 'OVERDUE';
    }).length;

    DateTime selectedPaidAt = DateTime.now();
    String selectedMethod = 'CASH';
    String selectedDestination = 'COMPANY_ACCOUNT';
    final notesController = TextEditingController();
    bool isSubmitting = false;
    final batchIdempotencyKey =
        'mob_batch_${agreement['id']}_${DateTime.now().microsecondsSinceEpoch}';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFA855F7), width: 1.2),
            ),
            title: Text(
              'Baixar ${selectedInstallments.length} boleto(s) em lote',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D0714),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF2A1B3D)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Parcelas: $numbersLabel',
                          style: const TextStyle(
                              color: Color(0xFFD8B4FE),
                              fontSize: 12,
                              fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Total da baixa: ${currencyFormat.format(totalReais)}',
                          style: const TextStyle(
                              color: Color(0xFF10B981),
                              fontSize: 15,
                              fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                  if (openAsaasCount > 0) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF38BDF8).withOpacity(0.13),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF38BDF8).withOpacity(0.5)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.sync_rounded,
                              size: 16, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$openAsaasCount cobrança(s) vinculada(s) serão baixadas automaticamente no Asaas via receiveInCash.',
                              style: const TextStyle(
                                  color: Color(0xFFBAE6FD),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: selectedPaidAt,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                        builder: (c, child) => Theme(
                          data: ThemeData.dark().copyWith(
                            colorScheme: const ColorScheme.dark(
                              primary: Color(0xFFA855F7),
                              surface: Color(0xFF160D24),
                            ),
                          ),
                          child: child!,
                        ),
                      );
                      if (picked != null) {
                        setDialogState(() => selectedPaidAt = picked);
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D0714),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2A1B3D)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Data do pagamento: ${dateFormat.format(selectedPaidAt)}',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13),
                          ),
                          const Icon(Icons.calendar_today_rounded,
                              size: 16, color: Color(0xFFA855F7)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedMethod,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Forma de Pagamento',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'CASH', child: Text('Dinheiro')),
                      DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                      DropdownMenuItem(
                          value: 'CREDIT', child: Text('Cartão de Crédito')),
                      DropdownMenuItem(
                          value: 'DEBIT', child: Text('Cartão de Débito')),
                      DropdownMenuItem(
                          value: 'BOLETO', child: Text('Boleto / Banco')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => selectedMethod = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedDestination,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Destino do Recurso',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'COMPANY_ACCOUNT',
                          child: Text('Conta da Empresa')),
                      DropdownMenuItem(
                          value: 'SELLER_HANDS',
                          child: Text('Em mãos do Vendedor')),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setDialogState(() => selectedDestination = v);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesController,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Observação (opcional)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar',
                    style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        setDialogState(() => isSubmitting = true);
                        try {
                          final ids = selectedInstallments
                              .map((i) => i['id']?.toString() ?? '')
                              .where((id) => id.isNotEmpty)
                              .toList();
                          final res = await _api.registerCreditPaymentBatch(
                            agreement['id'].toString(),
                            installmentIds: ids,
                            paymentMethod: selectedMethod,
                            destination: selectedDestination,
                            paidAt: selectedPaidAt.toIso8601String(),
                            notes: notesController.text.trim(),
                            idempotencyKey: batchIdempotencyKey,
                          );
                          if (!mounted) return;
                          Navigator.pop(ctx);
                          final syncMap = res['asaasSync'] is Map
                              ? Map<String, dynamic>.from(
                                  res['asaasSync'] as Map)
                              : null;
                          final syncMsg = syncMap?['message']?.toString() ??
                              'Baixa em lote registrada com sucesso!';
                          final bool syncWarn =
                              syncMap != null &&
                              syncMap['attempted'] == true &&
                              syncMap['synced'] != true;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(syncMsg),
                              backgroundColor: syncWarn
                                  ? const Color(0xFFF59E0B)
                                  : const Color(0xFF10B981),
                              duration: const Duration(seconds: 4),
                            ),
                          );
                          onSettled();
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Erro na baixa em lote: ${e.toString().replaceFirst('Exception: ', '')}'),
                                  backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Confirmar Baixa em Lote'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditInstallmentDialog(
    Map<String, dynamic> agreement,
    Map<String, dynamic> inst, {
    required VoidCallback onSaved,
  }) {
    final instId = inst['id']?.toString() ?? '';
    final instNumber = inst['installmentNumber'];
    final currentAmountReais =
        ((inst['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
    final initialDue =
        DateTime.tryParse(inst['dueDate']?.toString() ?? '') ?? DateTime.now();

    final asaasCharge = inst['asaasCharge'] is Map
        ? Map<String, dynamic>.from(inst['asaasCharge'] as Map)
        : null;
    final asaasSt = asaasCharge?['status']?.toString().toUpperCase() ?? '';
    final hasOpenAsaas =
        asaasCharge != null && (asaasSt == 'PENDING' || asaasSt == 'OVERDUE');

    DateTime selectedDueDate = initialDue;
    final valueCtrl =
        TextEditingController(text: currentAmountReais.toStringAsFixed(2));
    final obsCtrl = TextEditingController();
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFA855F7), width: 1.2),
            ),
            title: Text(
              'Editar Parcela #$instNumber',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasOpenAsaas) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF38BDF8).withOpacity(0.13),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF38BDF8).withOpacity(0.5)),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.sync_rounded,
                              size: 16, color: Color(0xFF38BDF8)),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Atualização automática no Asaas ativa: vencimento e valor serão sincronizados no boleto/fatura (mínimo R\$ 5,00).',
                              style: TextStyle(
                                  color: Color(0xFFBAE6FD),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: selectedDueDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                        builder: (c, child) => Theme(
                          data: ThemeData.dark().copyWith(
                            colorScheme: const ColorScheme.dark(
                              primary: Color(0xFFA855F7),
                              surface: Color(0xFF160D24),
                            ),
                          ),
                          child: child!,
                        ),
                      );
                      if (picked != null) {
                        setDialogState(() => selectedDueDate = picked);
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D0714),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2A1B3D)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Vencimento: ${dateFormat.format(selectedDueDate)}',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13),
                          ),
                          const Icon(Icons.edit_calendar_rounded,
                              size: 16, color: Color(0xFFA855F7)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: valueCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Valor da Parcela (R\$)',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixText: 'R\$ ',
                      filled: true,
                      fillColor: Color(0xFF0D0714),
                      enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: obsCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Motivo / Observação (opcional)',
                      labelStyle: TextStyle(color: Colors.white70),
                      filled: true,
                      fillColor: Color(0xFF0D0714),
                      enabledBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar',
                    style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFA855F7),
                    foregroundColor: Colors.white),
                onPressed: isSaving
                    ? null
                    : () async {
                        final parsedVal = double.tryParse(
                            valueCtrl.text.replaceAll(',', '.'));
                        if (parsedVal == null || parsedVal <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content:
                                    Text('Informe um valor válido maior que zero.')),
                          );
                          return;
                        }
                        if (hasOpenAsaas && parsedVal < 5.0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Valor mínimo para boleto Asaas é R\$ 5,00.'),
                                backgroundColor: Colors.orange),
                          );
                          return;
                        }

                        final dueYmd =
                            DateFormat('yyyy-MM-dd').format(selectedDueDate);
                        setDialogState(() => isSaving = true);
                        try {
                          final res = await _api.updateCreditInstallment(
                            agreement['id'].toString(),
                            instId,
                            dueDate: dueYmd,
                            amountCents: (parsedVal * 100).round(),
                            notes: obsCtrl.text.trim().isNotEmpty
                                ? obsCtrl.text.trim()
                                : null,
                          );
                          if (!mounted) return;
                          Navigator.pop(ctx);
                          final syncMap = res['asaasSync'] is Map
                              ? Map<String, dynamic>.from(
                                  res['asaasSync'] as Map)
                              : null;
                          final syncMsg = syncMap?['message']?.toString() ??
                              'Parcela atualizada com sucesso!';
                          final bool syncWarn =
                              syncMap != null &&
                              syncMap['attempted'] == true &&
                              syncMap['synced'] != true;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(syncMsg),
                              backgroundColor: syncWarn
                                  ? const Color(0xFFF59E0B)
                                  : const Color(0xFF10B981),
                              duration: const Duration(seconds: 4),
                            ),
                          );
                          onSaved();
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(
                                      'Erro ao editar parcela: ${e.toString().replaceFirst('Exception: ', '')}'),
                                  backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Salvar Alterações'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPaymentsHistory(List payments) {
    if (payments.isEmpty) {
      return const Text('Nenhum pagamento registrado ainda.', style: TextStyle(color: Colors.white54, fontSize: 12));
    }

    return Column(
      children: payments.map((p) {
        final paymentId = p['id']?.toString() ?? '';
        final amount = ((p['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
        final date = DateTime.tryParse(p['paidAt'] ?? '');
        final dateStr = date != null ? dateFormat.format(date) : '';
        final method = p['paymentMethod']?.toString() ?? 'CASH';
        final receiver = p['receiver']?['name'] ?? 'Admin';
        final isReversed = p['isReversed'] == true;

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF0D0714),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isReversed ? const Color(0xFFEF4444).withOpacity(0.3) : const Color(0xFF2A1B3D),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        currencyFormat.format(amount),
                        style: TextStyle(
                          color: isReversed ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          decoration: isReversed ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (isReversed) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444).withOpacity(0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('ESTORNADO', style: TextStyle(color: Color(0xFFEF4444), fontSize: 9)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$dateStr · $method · Recebido por: $receiver',
                    style: TextStyle(color: Colors.white.withOpacity(0.5), fontSize: 10),
                  ),
                ],
              ),
              if (!isReversed)
                TextButton(
                  onPressed: () => _showReversePaymentDialog(paymentId, amount),
                  child: const Text(
                    'Estornar',
                    style: TextStyle(color: Color(0xFFEF4444), fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildRenegotiationsHistory(List renegotiations) {
    return Column(
      children: renegotiations.map((r) {
        final reason = r['reason']?.toString() ?? '';
        final count = r['newInstallmentsCount'] ?? 1;
        final date = DateTime.tryParse(r['createdAt'] ?? '');
        final dateStr = date != null ? dateFormat.format(date) : '';
        final author = r['author']?['name'] ?? 'Admin';

        return Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF0D0714),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF2A1B3D)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Em $dateStr por $author ($count parcelas)',
                style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                'Motivo: $reason',
                style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 11),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // DIÁLOGOS DE AÇÃO
  // ══════════════════════════════════════════════════════════════════════════
  void _showRegisterPaymentDialog(
    Map<String, dynamic> agreement, {
    Map<String, dynamic>? lockedInstallment,
  }) {
    final remainingPrincipalCents = (agreement['remainingPrincipalCents'] as num?)?.toInt() ?? 0;
    final remainingChargesCents = (agreement['remainingChargesCents'] as num?)?.toInt() ?? 0;
    final totalRemainingCents = remainingPrincipalCents + remainingChargesCents;
    final remaining = totalRemainingCents > 0
        ? totalRemainingCents / 100.0
        : ((agreement['remainingPrincipal'] as num?)?.toDouble() ?? 0.0);

    final rawInstallments = (agreement['installments'] as List?) ?? [];
    final openInstallments = rawInstallments
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((inst) {
          final st = inst['status']?.toString() ?? 'PENDING';
          final amt = (inst['amountCents'] as num?)?.toInt() ?? 0;
          final pd = (inst['paidCents'] as num?)?.toInt() ?? 0;
          return st != 'PAID' && st != 'RENEGOTIATED' && (amt - pd) > 0;
        })
        .toList();

    final shortDueFmt = DateFormat('dd/MM');
    double initialAmount = remaining;
    String selectedInstallmentKey = 'AUTO';

    if (lockedInstallment != null) {
      final lAmt = (lockedInstallment['amountCents'] as num?)?.toInt() ?? 0;
      final lPaid = (lockedInstallment['paidCents'] as num?)?.toInt() ?? 0;
      initialAmount = ((lAmt - lPaid).clamp(0, 999999999)) / 100.0;
      selectedInstallmentKey = lockedInstallment['id']?.toString() ?? 'AUTO';
    } else if (openInstallments.isNotEmpty) {
      final firstOpen = openInstallments.first;
      final fAmt = (firstOpen['amountCents'] as num?)?.toInt() ?? 0;
      final fPaid = (firstOpen['paidCents'] as num?)?.toInt() ?? 0;
      initialAmount = ((fAmt - fPaid).clamp(0, 999999999)) / 100.0;
    }

    final amountController = TextEditingController(text: initialAmount.toStringAsFixed(2));
    final notesController = TextEditingController();
    String selectedMethod = 'CASH';
    String selectedDestination = 'SELLER_HANDS';
    bool isSubmitting = false;
    final attemptIdempotencyKey =
        'mob_${agreement['id']}_${DateTime.now().microsecondsSinceEpoch}';

    Map<String, dynamic>? resolveActiveTargetInst(String key) {
      if (lockedInstallment != null) return lockedInstallment;
      if (key == 'AUTO') {
        return openInstallments.isNotEmpty ? openInstallments.first : null;
      }
      for (final inst in openInstallments) {
        if (inst['id']?.toString() == key) return inst;
      }
      return null;
    }

    bool hasOpenAsaasCharge(Map<String, dynamic>? inst) {
      if (inst == null) return false;
      final chg = inst['asaasCharge'];
      if (chg is! Map) return false;
      final st = chg['status']?.toString().toUpperCase() ?? '';
      return st == 'PENDING' || st == 'OVERDUE';
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final targetInst = resolveActiveTargetInst(selectedInstallmentKey);
          final willSyncAsaas = hasOpenAsaasCharge(targetInst);
          final lockedDue = lockedInstallment != null
              ? DateTime.tryParse(lockedInstallment['dueDate']?.toString() ?? '')
              : null;

          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF2A1B3D)),
            ),
            title: Text(
              lockedInstallment != null
                  ? 'Baixar Parcela #${lockedInstallment['installmentNumber']}'
                  : 'Registrar Baixa de Parcela',
              style: const TextStyle(color: Colors.white, fontSize: 16),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Saldo total em aberto: ${currencyFormat.format(remaining)}',
                    style: const TextStyle(color: Color(0xFFA855F7), fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  if (lockedInstallment != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFA855F7).withOpacity(0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.5)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.lock_outline_rounded, size: 15, color: Color(0xFFD8B4FE)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Parcela travada: #${lockedInstallment['installmentNumber']} • Venc. ${lockedDue != null ? dateFormat.format(lockedDue) : "---"}',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (openInstallments.isNotEmpty)
                    DropdownButtonFormField<String>(
                      value: selectedInstallmentKey,
                      isExpanded: true,
                      dropdownColor: const Color(0xFF160D24),
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      decoration: const InputDecoration(
                        labelText: 'Selecionar Parcela',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'AUTO',
                          child: Text('Automático (próxima em aberto)', overflow: TextOverflow.ellipsis),
                        ),
                        ...openInstallments.map((inst) {
                          final idStr = inst['id']?.toString() ?? '';
                          final instNumber = inst['installmentNumber'];
                          final unpaid = (((inst['amountCents'] as num?)?.toInt() ?? 0) -
                                  ((inst['paidCents'] as num?)?.toInt() ?? 0)) /
                              100.0;
                          final d = DateTime.tryParse(inst['dueDate']?.toString() ?? '');
                          final dLabel = d != null ? shortDueFmt.format(d) : '--/--';
                          return DropdownMenuItem(
                            value: idStr,
                            child: Text(
                              'Parcela #$instNumber — ${currencyFormat.format(unpaid)} — Venc. $dLabel',
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (val) {
                        if (val == null) return;
                        setDialogState(() {
                          selectedInstallmentKey = val;
                          final chosen = resolveActiveTargetInst(val);
                          if (chosen != null) {
                            final unpaid = (((chosen['amountCents'] as num?)?.toInt() ?? 0) -
                                    ((chosen['paidCents'] as num?)?.toInt() ?? 0)) /
                                100.0;
                            amountController.text = unpaid.toStringAsFixed(2);
                          }
                        });
                      },
                    ),
                  if (willSyncAsaas) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF38BDF8).withOpacity(0.13),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.5)),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.sync_rounded, size: 16, color: Color(0xFF38BDF8)),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Também dará baixa automática no Asaas (receiveInCash) na cobrança vinculada a esta parcela.',
                              style: TextStyle(color: Color(0xFFBAE6FD), fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: amountController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Valor do Recebimento (R\$)',
                      labelStyle: TextStyle(color: Colors.white70),
                      prefixText: 'R\$ ',
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: selectedMethod,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Forma de Pagamento',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'CASH', child: Text('Dinheiro')),
                      DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                      DropdownMenuItem(value: 'CREDIT', child: Text('Cartão de Crédito')),
                      DropdownMenuItem(value: 'DEBIT', child: Text('Cartão de Débito')),
                    ],
                    onChanged: (v) => setDialogState(() => selectedMethod = v!),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: selectedDestination,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Destino do Recurso',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'SELLER_HANDS', child: Text('Em mãos do Vendedor')),
                      DropdownMenuItem(value: 'COMPANY_ACCOUNT', child: Text('Conta da Empresa')),
                    ],
                    onChanged: (v) => setDialogState(() => selectedDestination = v!),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: notesController,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Observações (opcional)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final val = double.tryParse(amountController.text.replaceAll(',', '.')) ?? 0.0;
                        if (val <= 0 || val > remaining + 0.009) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Valor inválido ou superior ao saldo devedor.')),
                          );
                          return;
                        }

                        final String? explicitInstId = lockedInstallment != null
                            ? lockedInstallment['id']?.toString()
                            : (selectedInstallmentKey != 'AUTO' ? selectedInstallmentKey : null);

                        setDialogState(() => isSubmitting = true);
                        try {
                          final res = await _api.registerCreditPayment(agreement['id'].toString(), {
                            'amount': val,
                            'paymentMethod': selectedMethod,
                            'destination': selectedDestination,
                            'notes': notesController.text.trim(),
                            'idempotencyKey': attemptIdempotencyKey,
                            if (explicitInstId != null && explicitInstId.isNotEmpty)
                              'installmentId': explicitInstId,
                          });
                          if (mounted) {
                            Navigator.pop(ctx);
                            final asaasSync = res['asaasSync'] is Map
                                ? Map<String, dynamic>.from(res['asaasSync'] as Map)
                                : null;
                            String snackMsg = 'Pagamento registrado com sucesso!';
                            Color snackBg = const Color(0xFF10B981);
                            if (asaasSync != null && asaasSync['attempted'] == true) {
                              if (asaasSync['synced'] == true) {
                                snackMsg = asaasSync['message']?.toString() ??
                                    'Baixa concluída e sincronizada automaticamente no Asaas (RECEIVED_IN_CASH)!';
                                snackBg = const Color(0xFF10B981);
                              } else {
                                snackMsg = asaasSync['message']?.toString() ??
                                    'Baixa local concluída, porém a sincronização no Asaas falhou no momento.';
                                snackBg = const Color(0xFFF59E0B);
                              }
                            }
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(snackMsg),
                                backgroundColor: snackBg,
                                duration: const Duration(seconds: 4),
                              ),
                            );
                            _refresh();
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Erro ao registrar pagamento: $e'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Confirmar Baixa'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showUnblockSellerDialog(String sellerId, String sellerName) {
    final reasonController = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFA855F7), width: 1.2),
          ),
          title: Text(
            'Desbloquear $sellerName',
            style: const TextStyle(
                color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Libera novamente o vendedor bloqueado preventivamente na conferência por QR. O desbloqueio é auditado no servidor.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                maxLines: 3,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Justificativa de desbloqueio *',
                  labelStyle: TextStyle(color: Colors.white70),
                  hintText: 'Ex.: Divergência regularizada pelo gestor...',
                  hintStyle: TextStyle(color: Colors.white30, fontSize: 12),
                  filled: true,
                  fillColor: Color(0xFF0D0714),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFF2A1B3D)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFA855F7)),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final reason = reasonController.text.trim();
                      if (reason.length < 5) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Informe uma justificativa (mínimo 5 caracteres).'),
                            backgroundColor: Colors.red,
                          ),
                        );
                        return;
                      }
                      setDialogState(() => isSubmitting = true);
                      try {
                        await _api.unblockSeller(sellerId, reason: reason);
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Vendedor desbloqueado com sucesso!'),
                              backgroundColor: Color(0xFF10B981),
                            ),
                          );
                          _loadAll();
                        }
                      } catch (e) {
                        setDialogState(() => isSubmitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Erro ao desbloquear: $e')),
                          );
                        }
                      }
                    },
              icon: isSubmitting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.lock_open_rounded, size: 16),
              label: Text(isSubmitting ? 'Liberando...' : 'Desbloquear'),
            ),
          ],
        ),
      ),
    );
  }

  void _showRenegotiateDialog(Map<String, dynamic> agreement) {
    final remaining = ((agreement['remainingPrincipalCents'] as num?)?.toDouble() ??
            (((agreement['remainingPrincipal'] as num?)?.toDouble() ?? 0.0) * 100.0)) /
        100.0;
    final priorCharges = ((agreement['remainingChargesCents'] as num?)?.toDouble() ??
            (((agreement['remainingCharges'] as num?)?.toDouble() ?? 0.0) * 100.0)) /
        100.0;
    int installmentsCount = 3;
    String periodicity = 'MONTHLY';
    DateTime firstDueDate = DateTime.now().add(const Duration(days: 30));
    final reasonController = TextEditingController();
    final chargesController = TextEditingController();
    final attemptIdempotencyKey =
        'reneg_${agreement['id']}_${DateTime.now().microsecondsSinceEpoch}';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final rawChargesText = chargesController.text.trim().replaceAll(',', '.');
          final additionalCharges =
              rawChargesText.isEmpty ? 0.0 : (double.tryParse(rawChargesText) ?? -1.0);
          final safeAdditionalCharges = additionalCharges < 0 ? 0.0 : additionalCharges;
          final totalSchedule = remaining + priorCharges + safeAdditionalCharges;

          return AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF2A1B3D)),
          ),
          title: const Text('Renegociar Saldo em Aberto', style: TextStyle(color: Colors.white, fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Principal em aberto: ${currencyFormat.format(remaining)}',
                  style: const TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.bold, fontSize: 13),
                ),
                if (priorCharges > 0 || safeAdditionalCharges > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Encargos separados (sem comissão): ${currencyFormat.format(priorCharges + safeAdditionalCharges)} | Novo total: ${currencyFormat.format(totalSchedule)}',
                    style: const TextStyle(color: Color(0xFFE9D5FF), fontSize: 11),
                  ),
                ],
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  value: installmentsCount,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Novo Número de Parcelas',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                  ),
                  items: List.generate(24, (i) => i + 1)
                      .map((n) => DropdownMenuItem(value: n, child: Text('$n parcela(s)')))
                      .toList(),
                  onChanged: (v) => setDialogState(() => installmentsCount = v!),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  value: periodicity,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Periodicidade',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'MONTHLY', child: Text('Mensal (30 em 30 dias)')),
                    DropdownMenuItem(value: 'BIWEEKLY', child: Text('Quinzenal (15 em 15 dias)')),
                  ],
                  onChanged: (v) {
                    setDialogState(() {
                      periodicity = v!;
                      firstDueDate = DateTime.now().add(Duration(days: periodicity == 'BIWEEKLY' ? 15 : 30));
                    });
                  },
                ),
                const SizedBox(height: 14),
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: firstDueDate,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (picked != null) {
                      setDialogState(() => firstDueDate = picked);
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Primeiro Vencimento',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    ),
                    child: Text(dateFormat.format(firstDueDate), style: const TextStyle(color: Colors.white)),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: chargesController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  onChanged: (_) => setDialogState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Encargos / Mora (R\$, opcional)',
                    hintText: '0,00',
                    hintStyle: TextStyle(color: Colors.white30),
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: reasonController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Justificativa da Renegociação *',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFA855F7))),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B), foregroundColor: Colors.white),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (reasonController.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Informe a justificativa da renegociação.')),
                        );
                        return;
                      }
                      if (additionalCharges < 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Valor de encargos inválido.')),
                        );
                        return;
                      }

                      final chargesCents = (safeAdditionalCharges * 100).round();
                      setDialogState(() => isSubmitting = true);
                      try {
                        await _api.renegotiateCreditAgreement(agreement['id'], {
                          'installmentsCount': installmentsCount,
                          'newInstallmentsCount': installmentsCount,
                          'periodicity': periodicity,
                          'firstDueDate': firstDueDate.toIso8601String(),
                          'chargesCents': chargesCents,
                          'reason': reasonController.text.trim(),
                          'idempotencyKey': attemptIdempotencyKey,
                        });
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Contrato renegociado com sucesso!'),
                              backgroundColor: Color(0xFFF59E0B),
                            ),
                          );
                          _refresh();
                        }
                      } catch (e) {
                        setDialogState(() => isSubmitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Erro ao renegociar: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Salvar Renegociação'),
            ),
          ],
        );
        },
      ),
    );
  }

  void _showReversePaymentDialog(String paymentId, double amount) {
    final reasonController = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFEF4444)),
          ),
          title: const Text('Estornar Recebimento', style: TextStyle(color: Color(0xFFEF4444), fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Valor a ser estornado: ${currencyFormat.format(amount)}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 10),
              const Text(
                'Esta ação recomporá o saldo devedor do contrato, reabrirá as parcelas e cancelará a comissão do vendedor.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: reasonController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Justificativa do Estorno *',
                  labelStyle: TextStyle(color: Colors.white70),
                  enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFEF4444))),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444), foregroundColor: Colors.white),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (reasonController.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Informe o motivo do estorno.')),
                        );
                        return;
                      }

                      setDialogState(() => isSubmitting = true);
                      try {
                        await _api.reverseCreditPayment(paymentId, reason: reasonController.text.trim());
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Recebimento estornado com sucesso!'),
                              backgroundColor: Color(0xFFEF4444),
                            ),
                          );
                          _refresh();
                        }
                      } catch (e) {
                        setDialogState(() => isSubmitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Erro ao estornar: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Confirmar Estorno'),
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // DIALOGS: PAGAMENTO DE COMISSÕES, ASAAS CONFIG, ALERTAS E EMISSÃO
  // ══════════════════════════════════════════════════════════════════════════
  void _showPayCommissionsDialog() {
    if (_selectedSellerId == null) return;
    final portfolio = _selectedSellerPortfolio ?? {};
    final releasedCommissions = (portfolio['releasedCommissions'] as List?) ?? [];
    final pendingAdjustments = (portfolio['pendingAdjustments'] as List?) ?? [];
    final double adjTotal = (portfolio['pendingAdjustmentsTotal'] as num?)?.toDouble() ?? 0.0;

    final selectedCommissionIds = <String>{};
    for (final c in releasedCommissions) {
      selectedCommissionIds.add(c['id'].toString());
    }

    final methodController = TextEditingController(text: 'PIX');
    final receiptController = TextEditingController();
    final notesController = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          double selectedSum = 0;
          for (final c in releasedCommissions) {
            if (selectedCommissionIds.contains(c['id'].toString())) {
              selectedSum += ((c['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
            }
          }
          final double netPayout = (selectedSum - adjTotal) > 0 ? (selectedSum - adjTotal) : 0.0;

          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF10B981)),
            ),
            title: const Text('Acerto de Comissões do Vendedor',
                style: TextStyle(color: Color(0xFF10B981), fontSize: 16, fontWeight: FontWeight.bold)),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Selecione as comissões a serem pagas:',
                        style: TextStyle(color: Colors.white70, fontSize: 12)),
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 180),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: releasedCommissions.length,
                        itemBuilder: (context, idx) {
                          final c = releasedCommissions[idx];
                          final cid = c['id'].toString();
                          final amount = ((c['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
                          final isChecked = selectedCommissionIds.contains(cid);
                          final clientName = c['agreement']?['buyerName']?.toString() ?? 'Cliente';

                          return CheckboxListTile(
                            value: isChecked,
                            activeColor: const Color(0xFF10B981),
                            checkColor: Colors.black,
                            dense: true,
                            title: Text(
                              '${c['type'] == 'DOWN_PAYMENT' ? 'Entrada' : 'Parcela'} · $clientName',
                              style: const TextStyle(color: Colors.white, fontSize: 11),
                            ),
                            subtitle: Text(
                              currencyFormat.format(amount),
                              style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 11),
                            ),
                            onChanged: (val) {
                              setDialogState(() {
                                if (val == true) {
                                  selectedCommissionIds.add(cid);
                                } else {
                                  selectedCommissionIds.remove(cid);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Comissões Selecionadas:', style: TextStyle(color: Colors.white70, fontSize: 11)),
                        Text(currencyFormat.format(selectedSum),
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    if (adjTotal > 0) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('(-) Desconto de Estorno (${pendingAdjustments.length}):', style: const TextStyle(color: Color(0xFFEF4444), fontSize: 11)),
                          Text('- ${currencyFormat.format(adjTotal)}',
                              style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ],
                    const Divider(color: Colors.white24, height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total Líquido a Pagar:',
                            style: TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.bold)),
                        Text(currencyFormat.format(netPayout),
                            style: const TextStyle(color: Color(0xFF10B981), fontSize: 15, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      value: methodController.text,
                      dropdownColor: const Color(0xFF160D24),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Forma de Pagamento',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                        DropdownMenuItem(value: 'TRANSFER', child: Text('Transferência Bancária')),
                        DropdownMenuItem(value: 'CASH', child: Text('Dinheiro em Mãos')),
                      ],
                      onChanged: (val) {
                        if (val != null) methodController.text = val;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: receiptController,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Comprovante / Chave Pix (opcional)',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesController,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Observações do Acerto',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.black),
                onPressed: (isSubmitting || selectedCommissionIds.isEmpty)
                    ? null
                    : () async {
                        setDialogState(() => isSubmitting = true);
                        try {
                          await _api.payCreditCommissionsBatch(
                            sellerId: _selectedSellerId!,
                            commissionIds: selectedCommissionIds.toList(),
                            paymentMethod: methodController.text,
                            receiptUrl: receiptController.text.trim(),
                            notes: notesController.text.trim(),
                            idempotencyKey: 'payout_${_selectedSellerId}_${DateTime.now().millisecondsSinceEpoch}',
                          );
                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Pagamento de comissões registrado com sucesso!'),
                                backgroundColor: Color(0xFF10B981),
                              ),
                            );
                            _refresh();
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Erro ao liquidar comissões: $e'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Text('Confirmar Pagamento', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAsaasConfigDialog() {
    String currentMode = _asaasConfig?['mode'] ?? 'DISABLED';
    final sandboxKeyCtrl = TextEditingController(text: _asaasConfig?['sandboxApiKey'] ?? '');
    final prodKeyCtrl = TextEditingController(text: _asaasConfig?['productionApiKey'] ?? '');
    final webhookSecretCtrl = TextEditingController(text: _asaasConfig?['webhookSecret'] ?? '');
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFF38BDF8)),
            ),
            title: Row(
              children: const [
                Icon(Icons.account_balance_rounded, color: Color(0xFF38BDF8), size: 20),
                SizedBox(width: 8),
                Text('Configuração Asaas', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.04),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Diretriz LGPD: Nunca envie dados ou fotos de crianças para o Asaas. Apenas dados do titular/responsável financeiro são transmitidos.\n\nModo padrão: DISABLED (100% crediário interno).',
                        style: TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text('Modo de Operação:', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      value: currentMode,
                      dropdownColor: const Color(0xFF160D24),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'DISABLED', child: Text('DISABLED (Crediário Interno sem emissão)')),
                        DropdownMenuItem(value: 'SANDBOX', child: Text('SANDBOX (Ambiente de Testes)')),
                        DropdownMenuItem(value: 'PRODUCTION', child: Text('PRODUCTION (Emissão Bancária Real)')),
                      ],
                      onChanged: (val) {
                        if (val != null) setDialogState(() => currentMode = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: sandboxKeyCtrl,
                      obscureText: true,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Chave API Sandbox (Servidor)',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: prodKeyCtrl,
                      obscureText: true,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Chave API Produção (Servidor)',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: webhookSecretCtrl,
                      obscureText: true,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: 'Token de Acesso do Webhook (asaas-access-token)',
                        labelStyle: TextStyle(color: Colors.white70),
                        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF38BDF8), foregroundColor: Colors.black),
                onPressed: isSaving
                    ? null
                    : () async {
                        setDialogState(() => isSaving = true);
                        try {
                          await _api.updateAsaasConfig({
                            'mode': currentMode,
                            'sandboxApiKey': sandboxKeyCtrl.text.trim(),
                            'productionApiKey': prodKeyCtrl.text.trim(),
                            'webhookSecret': webhookSecretCtrl.text.trim(),
                          });
                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Configuração Asaas atualizada com sucesso!'),
                                backgroundColor: Color(0xFF38BDF8),
                              ),
                            );
                            _refresh();
                          }
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Erro ao atualizar Asaas: $e'), backgroundColor: Colors.red),
                            );
                          }
                        }
                      },
                child: isSaving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Text('Salvar Configuração', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showAsaasDuplicateAlertsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Colors.amberAccent),
        ),
        title: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, color: Colors.amberAccent, size: 22),
            SizedBox(width: 8),
            Text('Pagamentos em Duplicidade',
                style: TextStyle(color: Colors.amberAccent, fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: _asaasDuplicateAlerts.isEmpty
              ? const Text('Nenhum pagamento em duplicidade pendente de conciliação.',
                  style: TextStyle(color: Colors.white70))
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _asaasDuplicateAlerts.length,
                  separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                  itemBuilder: (context, idx) {
                    final alert = _asaasDuplicateAlerts[idx];
                    final amount = ((alert['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
                    final aid = alert['id'].toString();

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Contrato: ${alert['agreement']?['buyerName'] ?? 'Cliente'} · Valor: ${currencyFormat.format(amount)}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          alert['notes'] ?? 'Pagamento bancário recebido após baixa manual prévia.',
                          style: const TextStyle(color: Colors.white60, fontSize: 11),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF10B981),
                                  side: const BorderSide(color: Color(0xFF10B981)),
                                  padding: const EdgeInsets.symmetric(vertical: 6),
                                ),
                                onPressed: () async {
                                  try {
                                    await _api.resolveAsaasDuplicateAlert(aid, 'ALLOCATE_NEXT');
                                    Navigator.pop(ctx);
                                    _refresh();
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Erro: $e'), backgroundColor: Colors.red),
                                    );
                                  }
                                },
                                child: const Text('Alocar na Próxima Parcela', style: TextStyle(fontSize: 10)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFEF4444),
                                  side: const BorderSide(color: Color(0xFFEF4444)),
                                  padding: const EdgeInsets.symmetric(vertical: 6),
                                ),
                                onPressed: () async {
                                  try {
                                    await _api.resolveAsaasDuplicateAlert(aid, 'REFUND');
                                    Navigator.pop(ctx);
                                    _refresh();
                                  } catch (e) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Erro: $e'), backgroundColor: Colors.red),
                                    );
                                  }
                                },
                                child: const Text('Marcar p/ Devolução', style: TextStyle(fontSize: 10)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar', style: TextStyle(color: Colors.white54)),
          ),
        ],
      ),
    );
  }

  Future<void> _emitAsaasCharges(String agreementId) async {
    try {
      final res = await _api.emitAsaasCharges(agreementId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message'] ?? 'Cobranças emitidas/enfileiradas com sucesso no Asaas!'),
            backgroundColor: const Color(0xFF38BDF8),
          ),
        );
        _refresh();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao emitir no Asaas: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // REVISÃO DE TEXTO WHATSAPP (SEM ENVIO AUTOMÁTICO E SEM DADOS DE CRIANÇA)
  // ══════════════════════════════════════════════════════════════════════════
  void _showWhatsAppReviewDialog(Map<String, dynamic> agreement, [Map<String, dynamic>? installment]) {
    final buyerName = agreement['buyerName']?.toString() ?? 'Cliente';
    final rawPhone = agreement['client']?['phone1'] ?? agreement['buyerPhone'] ?? agreement['client']?['phone2'] ?? '';
    final phoneController = TextEditingController(text: rawPhone.toString().replaceAll(RegExp(r'\D'), ''));

    final rawCompanyName = agreement['companyName']?.toString().trim();
    final companyLabel = (rawCompanyName != null &&
            rawCompanyName.isNotEmpty &&
            rawCompanyName != 'Select Photo Default')
        ? rawCompanyName
        : (_api.companyDisplayName ?? 'nossa equipe');

    final totalSale = (agreement['totalSale'] as num?)?.toDouble() ??
        (((agreement['totalSaleCents'] as num?)?.toDouble() ?? 0.0) / 100.0);
    final installmentsCount = (agreement['installmentsCount'] as num?)?.toInt() ?? 1;
    final periodicityLabel =
        agreement['periodicity']?.toString() == 'BIWEEKLY' ? 'quinzenal' : 'mensal';
    final totalSaleStr = currencyFormat.format(totalSale);

    final customCreditTpl =
        _whatsappTemplates['whatsappCreditCollectionTemplate']?.toString().trim();
    final companyPix = _whatsappTemplates['companyPixKey']?.toString().trim();

    String defaultMessage = '';
    if (customCreditTpl != null && customCreditTpl.isNotEmpty) {
      if (installment != null) {
        final amount = ((installment['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
        final due = DateTime.tryParse(installment['dueDate'] ?? '');
        final dueStr = due != null ? dateFormat.format(due) : 'em aberto';
        defaultMessage = ApiService.renderWhatsAppTemplate(
          customCreditTpl,
          cliente: buyerName,
          valor: currencyFormat.format(amount),
          vencimento: dueStr,
          pix: companyPix,
          empresa: companyLabel,
        );
      } else {
        final remaining = ((agreement['remainingPrincipalCents'] as num?)?.toDouble() ?? 0.0) > 0
            ? ((agreement['remainingPrincipalCents'] as num).toDouble() / 100.0)
            : ((agreement['remainingPrincipal'] as num?)?.toDouble() ?? 0.0);
        final nextDue = DateTime.tryParse(agreement['nextDueDate']?.toString() ?? '');
        final dueStr = nextDue != null ? dateFormat.format(nextDue) : 'em aberto';
        defaultMessage = ApiService.renderWhatsAppTemplate(
          customCreditTpl,
          cliente: buyerName,
          valor: currencyFormat.format(remaining),
          vencimento: dueStr,
          pix: companyPix,
          empresa: companyLabel,
        );
      }
    } else if (installment != null) {
      final instNum = installment['installmentNumber']?.toString() ?? '1';
      final amount = ((installment['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
      final due = DateTime.tryParse(installment['dueDate'] ?? '');
      final dueStr = due != null ? dateFormat.format(due) : 'vencimento';
      defaultMessage =
          'Olá, $buyerName! Tudo bem?\n'
          'Aqui é da equipe $companyLabel.\n\n'
          'Passando para lembrar de forma amigável sobre a sua compra no valor total de $totalSaleStr '
          '(parcelamento em ${installmentsCount}x, periodicidade $periodicityLabel), '
          'referente à parcela nº $instNum/$installmentsCount no valor de ${currencyFormat.format(amount)}, com vencimento em $dueStr.\n\n'
          'Caso já tenha realizado o pagamento, por favor desconsidere este aviso.\n'
          'Se precisar de 2ª via, boleto ou chave Pix, estamos à disposição para ajudar!';
    } else {
      final remaining = ((agreement['remainingPrincipalCents'] as num?)?.toDouble() ?? 0.0) > 0
          ? ((agreement['remainingPrincipalCents'] as num).toDouble() / 100.0)
          : ((agreement['remainingPrincipal'] as num?)?.toDouble() ?? 0.0);
      defaultMessage =
          'Olá, $buyerName! Tudo bem?\n'
          'Aqui é da equipe $companyLabel.\n\n'
          'Passando para informar o resumo da sua compra no valor total de $totalSaleStr '
          '(parcelamento em ${installmentsCount}x, periodicidade $periodicityLabel). '
          'O saldo atual em aberto é de ${currencyFormat.format(remaining)}.\n\n'
          'Caso queira consultar suas parcelas, obter 2ª via ou realizar a quitação antecipada, estamos à disposição para ajudar!';
    }

    if (installment != null) {
      final instCharge = installment['asaasCharge'] is Map
          ? Map<String, dynamic>.from(installment['asaasCharge'] as Map)
          : null;
      final invUrl = (instCharge?['invoiceUrl'] ?? installment['invoiceUrl'] ?? '').toString().trim();
      final slipUrl = (instCharge?['bankSlipUrl'] ?? installment['bankSlipUrl'] ?? '').toString().trim();
      final chargeLink = invUrl.isNotEmpty ? invUrl : slipUrl;
      if (chargeLink.isNotEmpty && !defaultMessage.contains(chargeLink)) {
        defaultMessage = '$defaultMessage\n\n📄 Link do Boleto / Pix: $chargeLink';
      }
    }

    final messageController = TextEditingController(text: defaultMessage);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF25D366)),
        ),
        title: Row(
          children: const [
            Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF25D366), size: 20),
            SizedBox(width: 8),
            Text('Revisão de Cobrança WhatsApp', style: TextStyle(color: Color(0xFF25D366), fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF25D366).withOpacity(0.3)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Icon(Icons.shield_outlined, color: Color(0xFF25D366), size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '🔒 Proteção e LGPD: O texto foi gerado exclusivamente com os dados do titular financeiro. Não há menção a fotos, crianças ou identificadores escolares. Revise antes de enviar.',
                          style: TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: phoneController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'WhatsApp do Titular (com DDD)',
                    labelStyle: TextStyle(color: Colors.white70),
                    prefixIcon: Icon(Icons.phone_rounded, color: Color(0xFF25D366), size: 18),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF25D366))),
                  ),
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 14),
                const Text('Mensagem a Enviar (Editável):', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                TextField(
                  controller: messageController,
                  maxLines: 7,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'Digite ou revise a mensagem...',
                    hintStyle: TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: Color(0xFF0D0714),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF25D366))),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 15, color: Colors.white70),
            label: const Text('Copiar Texto', style: TextStyle(color: Colors.white70)),
            style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.white24)),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: messageController.text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Mensagem copiada para a área de transferência!'), backgroundColor: Color(0xFF10B981)),
              );
            },
          ),
          ElevatedButton.icon(
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('Abrir WhatsApp', style: TextStyle(fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.black,
            ),
            onPressed: () async {
              final raw = phoneController.text.replaceAll(RegExp(r'\D'), '');
              if (raw.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Telefone inválido ou não informado.'), backgroundColor: Colors.red),
                );
                return;
              }
              final fullNum = raw.startsWith('55') ? raw : '55$raw';
              final encodedMsg = Uri.encodeComponent(messageController.text);
              final uri = Uri.parse('https://wa.me/$fullNum?text=$encodedMsg');
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
                if (mounted) Navigator.pop(ctx);
              } else {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Não foi possível abrir o WhatsApp no aparelho.'), backgroundColor: Colors.red),
                  );
                }
              }
            },
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ABA: FECHAMENTOS MENSAIS DE CREDIÁRIO (10% SOBRE PARCELAS POSTERIORES)
  // ══════════════════════════════════════════════════════════════════════════
  Widget _buildMonthlyClosingsTab() {
    return RefreshIndicator(
      color: const Color(0xFFA855F7),
      backgroundColor: const Color(0xFF160D24),
      onRefresh: _loadMonthlyClosings,
      child: _isLoadingMonthlyClosings
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFA855F7)))
          : SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildClosingDatesConfigCard(),
                  const SizedBox(height: 16),
                  _buildMonthlyClosingKpis(),
                  const SizedBox(height: 16),
                  _buildMonthlyClosingFilterBar(),
                  const SizedBox(height: 16),
                  _buildMonthlyClosingsList(),
                ],
              ),
            ),
    );
  }

  Widget _buildClosingDatesConfigCard() {
    final now = DateTime.now();
    final defaultStart = DateTime(now.year, now.month, 1);
    final defaultEnd = DateTime(now.year, now.month + 1, 0);
    final defaultPayout = DateTime(now.year, now.month + 1, 5);

    final startDate = _closingConfig?['startDate'] != null
        ? (DateTime.tryParse(_closingConfig!['startDate'].toString()) ?? defaultStart)
        : defaultStart;
    final endDate = _closingConfig?['endDate'] != null
        ? (DateTime.tryParse(_closingConfig!['endDate'].toString()) ?? defaultEnd)
        : defaultEnd;
    final payoutDate = _closingConfig?['payoutDate'] != null
        ? (DateTime.tryParse(_closingConfig!['payoutDate'].toString()) ?? defaultPayout)
        : defaultPayout;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.45), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: const [
              Icon(Icons.edit_calendar_rounded, color: Color(0xFFA855F7), size: 20),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Período de Fechamento e Pagamento',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildClosingStat('Início do Fechamento', dateFormat.format(startDate), const Color(0xFF38BDF8)),
              ),
              Expanded(
                child: _buildClosingStat('Término do Fechamento', dateFormat.format(endDate), const Color(0xFF38BDF8)),
              ),
              Expanded(
                child: _buildClosingStat('Data p/ Pagar Vendedor', dateFormat.format(payoutDate), const Color(0xFF10B981)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.settings_rounded, size: 15),
              label: const Text(
                'Configurar Datas de Fechamento',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => _showConfigureClosingDatesDialog(startDate, endDate, payoutDate),
            ),
          ),
        ],
      ),
    );
  }

  void _showConfigureClosingDatesDialog(DateTime initialStart, DateTime initialEnd, DateTime initialPayout) {
    DateTime pickedStart = DateTime(initialStart.year, initialStart.month, initialStart.day);
    DateTime pickedEnd = DateTime(initialEnd.year, initialEnd.month, initialEnd.day);
    DateTime pickedPayout = DateTime(initialPayout.year, initialPayout.month, initialPayout.day);
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> selectDate(int which) async {
            final initial = which == 0 ? pickedStart : (which == 1 ? pickedEnd : pickedPayout);
            final chosen = await showDatePicker(
              context: ctx,
              initialDate: initial,
              firstDate: DateTime(2024, 1, 1),
              lastDate: DateTime(2030, 12, 31),
            );
            if (chosen != null) {
              setDialogState(() {
                if (which == 0) {
                  pickedStart = chosen;
                  if (pickedEnd.isBefore(pickedStart)) {
                    pickedEnd = pickedStart;
                  }
                } else if (which == 1) {
                  pickedEnd = chosen;
                } else {
                  pickedPayout = chosen;
                }
              });
            }
          }

          Widget dateRow(String label, DateTime value, VoidCallback onTap, Color accent) {
            return InkWell(
              onTap: isSaving ? null : onTap,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D0714),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withOpacity(0.5)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                        const SizedBox(height: 4),
                        Text(
                          dateFormat.format(value),
                          style: TextStyle(color: accent, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ],
                    ),
                    Icon(Icons.calendar_today_rounded, color: accent, size: 18),
                  ],
                ),
              ),
            );
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFA855F7)),
            ),
            title: Row(
              children: const [
                Icon(Icons.edit_calendar_rounded, color: Color(0xFFA855F7), size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Configurar Datas do Fechamento',
                    style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Defina o período de início e término para contabilizar a comissão das parcelas pagas (boletos) e a data programada para pagar o vendedor.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  dateRow('Data de Início da Contabilização', pickedStart, () => selectDate(0), const Color(0xFF38BDF8)),
                  dateRow('Data de Término da Contabilização', pickedEnd, () => selectDate(1), const Color(0xFF38BDF8)),
                  dateRow('Data para Pagar o Vendedor', pickedPayout, () => selectDate(2), const Color(0xFF10B981)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFA855F7),
                  foregroundColor: Colors.white,
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                        if (pickedEnd.isBefore(pickedStart)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('A data de término não pode ser anterior à data de início.'),
                              backgroundColor: Colors.red,
                            ),
                          );
                          return;
                        }
                        setDialogState(() => isSaving = true);
                        try {
                          final updated = await _api.updateCreditClosingConfig(
                            startDate: pickedStart.toIso8601String(),
                            endDate: pickedEnd.toIso8601String(),
                            payoutDate: pickedPayout.toIso8601String(),
                          );
                          if (mounted) {
                            setState(() {
                              _closingConfig = updated;
                            });
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Datas do fechamento e pagamento salvas com sucesso!'),
                                backgroundColor: Color(0xFF10B981),
                              ),
                            );
                            _refresh();
                          }
                        } catch (e) {
                          setDialogState(() => isSaving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Erro ao salvar datas: $e'),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        }
                      },
                child: isSaving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Salvar Configuração', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMonthlyClosingKpis() {
    double totalPendente = 0;
    double totalPago = 0;
    int competenciasAberto = 0;

    for (final c in _monthlyClosings) {
      final rem = ((c['remainingBalanceCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
      final paid = ((c['paidAmountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
      totalPendente += rem;
      totalPago += paid;
      if (c['status'] == 'CLOSED' || c['status'] == 'PARTIALLY_PAID') {
        competenciasAberto++;
      }
    }

    return Row(
      children: [
        Expanded(
          child: _buildKpiCard(
            title: 'A Repassar (10%)',
            subtitle: '$competenciasAberto competência(s) a quitar',
            value: currencyFormat.format(totalPendente),
            icon: Icons.pending_actions_rounded,
            accentColor: totalPendente > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _buildKpiCard(
            title: 'Total Quitado',
            subtitle: 'Comissões de parcelas pagas',
            value: currencyFormat.format(totalPago),
            icon: Icons.check_circle_outline_rounded,
            accentColor: const Color(0xFF10B981),
          ),
        ),
      ],
    );
  }

  Widget _buildMonthlyClosingFilterBar() {
    final competences = _getCompetenceOptions();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2A1B3D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: const [
                  Icon(Icons.filter_list_rounded, color: Color(0xFFA855F7), size: 18),
                  SizedBox(width: 8),
                  Text('Filtros do Fechamento', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: const Text('Processar Mês Fechado', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFA855F7),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                onPressed: _showProcessMonthlyClosingDialog,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              // Competência
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('dropdown_closing_competence'),
                  value: _selectedClosingCompetence,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                  decoration: const InputDecoration(
                    labelText: 'Competência',
                    labelStyle: TextStyle(color: Colors.white70, fontSize: 11),
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  ),
                  items: competences.map((c) {
                    return DropdownMenuItem(
                      value: c,
                      child: Text(c == 'ALL' ? 'Todas as Competências' : c, style: const TextStyle(fontSize: 11)),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedClosingCompetence = val);
                      _loadMonthlyClosings();
                    }
                  },
                ),
              ),
              const SizedBox(width: 8),
              // Vendedor
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('dropdown_closing_seller'),
                  value: _selectedClosingSellerId ?? 'ALL',
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                  decoration: const InputDecoration(
                    labelText: 'Vendedor',
                    labelStyle: TextStyle(color: Colors.white70, fontSize: 11),
                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  ),
                  items: [
                    const DropdownMenuItem(value: 'ALL', child: Text('Todos os Vendedores', style: TextStyle(fontSize: 11))),
                    ..._monthlySellersSummary.map((s) => DropdownMenuItem(
                          value: (s['sellerId'] ?? s['id'])?.toString() ?? '',
                          child: Text(
                            (s['sellerName'] ?? s['name'])?.toString() ?? 'Vendedor',
                            style: const TextStyle(fontSize: 11),
                            overflow: TextOverflow.ellipsis,
                          ),
                        )),
                  ],
                  onChanged: (val) {
                    setState(() {
                      _selectedClosingSellerId = (val == null || val == 'ALL') ? null : val;
                    });
                    _loadMonthlyClosings();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Status Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildClosingStatusChip('Todos os Status', 'ALL'),
                const SizedBox(width: 8),
                _buildClosingStatusChip('Aguardando Repasse', 'CLOSED'),
                const SizedBox(width: 8),
                _buildClosingStatusChip('Parcialmente Pagos', 'PARTIALLY_PAID'),
                const SizedBox(width: 8),
                _buildClosingStatusChip('Quitados / Pagos', 'PAID'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClosingStatusChip(String label, String statusKey) {
    final isSelected = _selectedClosingStatus == statusKey;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (val) {
        if (val) {
          setState(() => _selectedClosingStatus = statusKey);
          _loadMonthlyClosings();
        }
      },
      selectedColor: const Color(0xFFA855F7).withOpacity(0.3),
      backgroundColor: const Color(0xFF160D24),
      side: BorderSide(
        color: isSelected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D),
      ),
      labelStyle: TextStyle(
        color: isSelected ? const Color(0xFFA855F7) : Colors.white70,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 11,
      ),
    );
  }

  Widget _buildMonthlyClosingsList() {
    if (_monthlyClosings.isEmpty) {
      final isCompSelected = _selectedClosingCompetence != 'ALL';
      final hasNoSellers = _monthlySellersSummary.isEmpty;

      return Container(
        padding: const EdgeInsets.all(32),
        alignment: Alignment.center,
        child: Column(
          children: [
            const Icon(Icons.event_busy_rounded, color: Colors.white24, size: 48),
            const SizedBox(height: 12),
            Text(
              hasNoSellers && isCompSelected
                  ? 'Nenhum vendedor possui movimentação comercial ou parcelas recebidas na competência $_selectedClosingCompetence.'
                  : 'Nenhum fechamento mensal de crediário encontrado com os filtros selecionados.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _monthlyClosings.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final closing = _monthlyClosings[index] as Map<String, dynamic>;
        return _buildMonthlyClosingCard(closing);
      },
    );
  }

  Widget _buildMonthlyClosingCard(Map<String, dynamic> c) {
    final closingId = c['id']?.toString() ?? '';
    final competence = c['competence']?.toString() ?? '---';
    final sellerName = c['seller']?['name']?.toString() ?? c['sellerName']?.toString() ?? 'Vendedor';
    final status = c['status']?.toString() ?? 'CLOSED';

    final base = (c['baseAmountCents'] != null)
        ? ((c['baseAmountCents'] as num).toDouble() / 100.0)
        : ((c['totalPrincipalReceived'] as num?)?.toDouble() ?? 0.0);
    final gross = (c['grossCommissionCents'] != null)
        ? ((c['grossCommissionCents'] as num).toDouble() / 100.0)
        : ((c['totalCommission'] as num?)?.toDouble() ?? 0.0);
    final adj = (c['adjustmentDeductionsCents'] != null)
        ? ((c['adjustmentDeductionsCents'] as num).toDouble() / 100.0)
        : ((c['adjustments'] as num?)?.toDouble() ?? 0.0);
    final net = (c['netCommissionCents'] != null)
        ? ((c['netCommissionCents'] as num).toDouble() / 100.0)
        : ((c['netCommission'] as num?)?.toDouble() ?? 0.0);
    final paid = (c['paidAmountCents'] != null)
        ? ((c['paidAmountCents'] as num).toDouble() / 100.0)
        : ((c['paidAmount'] as num?)?.toDouble() ?? 0.0);
    final remaining = (c['remainingBalanceCents'] != null)
        ? ((c['remainingBalanceCents'] as num).toDouble() / 100.0)
        : ((c['remainingBalance'] as num?)?.toDouble() ?? 0.0);

    Color statusColor = const Color(0xFFEF4444);
    String statusLabel = 'A PAGAR';
    if (status == 'PAID' || remaining == 0) {
      statusColor = const Color(0xFF10B981);
      statusLabel = 'QUITADO';
    } else if (status == 'PARTIALLY_PAID') {
      statusColor = const Color(0xFFF59E0B);
      statusLabel = 'PARCIAL';
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: remaining > 0 ? statusColor.withOpacity(0.5) : const Color(0xFF2A1B3D),
          width: 1.2,
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFA855F7).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.calendar_month_rounded, color: Color(0xFFA855F7), size: 18),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Competência: $competence',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      Text(
                        'Vendedor: $sellerName',
                        style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 11),
                      ),
                      if (c['startDate'] != null && c['endDate'] != null)
                        Builder(
                          builder: (_) {
                            final sd = DateTime.tryParse(c['startDate'].toString());
                            final ed = DateTime.tryParse(c['endDate'].toString());
                            final pd = c['payoutDate'] != null
                                ? DateTime.tryParse(c['payoutDate'].toString())
                                : (_closingConfig?['payoutDate'] != null
                                    ? DateTime.tryParse(_closingConfig!['payoutDate'].toString())
                                    : null);
                            return Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                'Período: ${sd != null ? dateFormat.format(sd) : '--'} a ${ed != null ? dateFormat.format(ed) : '--'}'
                                '${pd != null ? ' • Pagar em: ${dateFormat.format(pd)}' : ''}',
                                style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 10, fontWeight: FontWeight.w600),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: statusColor.withOpacity(0.6)),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: Color(0xFF2A1B3D), height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _buildClosingStat('Base Parcelas', currencyFormat.format(base), Colors.white70),
              ),
              Expanded(
                child: _buildClosingStat('Comissão (10%)', currencyFormat.format(gross), const Color(0xFF38BDF8)),
              ),
              if (adj > 0)
                Expanded(
                  child: _buildClosingStat('(-) Estornos', '- ${currencyFormat.format(adj)}', const Color(0xFFEF4444)),
                ),
              Expanded(
                child: _buildClosingStat('Líquido Final', currencyFormat.format(net), const Color(0xFF10B981)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.25),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Text('Já Repassado: ', style: TextStyle(color: Colors.white54, fontSize: 11)),
                    Text(currencyFormat.format(paid), style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                  ],
                ),
                Row(
                  children: [
                    const Text('Saldo Restante: ', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                    Text(
                      currencyFormat.format(remaining),
                      style: TextStyle(
                        color: remaining > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.receipt_outlined, size: 14, color: Color(0xFFA855F7)),
                label: const Text('Extrato Detalhado', style: TextStyle(color: Color(0xFFA855F7), fontSize: 11)),
                onPressed: () => _openMonthlyClosingDetailsModal(closingId),
              ),
              if (remaining > 0) ...[
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  icon: const Icon(Icons.check_circle_rounded, size: 14),
                  label: const Text('Quitar / Acerto', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  onPressed: () => _showMonthlyPayoutDialog(c),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildClosingStat(String title, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: Colors.white.withOpacity(0.45), fontSize: 9), overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
      ],
    );
  }

  void _showMonthlyPayoutDialog(Map<String, dynamic> closing) {
    final closingId = closing['id']?.toString() ?? '';
    final sellerName = closing['seller']?['name']?.toString() ?? 'Vendedor';
    final competence = closing['competence']?.toString() ?? '';
    final remaining = ((closing['remainingBalanceCents'] as num?)?.toDouble() ?? 0.0) / 100.0;

    final amountCtrl = TextEditingController(text: remaining.toStringAsFixed(2));
    final receiptCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String method = 'PIX';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF10B981)),
          ),
          title: Row(
            children: const [
              Icon(Icons.payments_rounded, color: Color(0xFF10B981), size: 20),
              SizedBox(width: 8),
              Text('Quitação de Comissão Mensal', style: TextStyle(color: Color(0xFF10B981), fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Vendedor: $sellerName', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                Text('Competência: $competence', style: const TextStyle(color: Color(0xFFA855F7), fontSize: 12)),
                const SizedBox(height: 8),
                Text('Saldo Restante a Repassar: ${currencyFormat.format(remaining)}',
                    style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 14),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Valor do Repasse (R\$) *',
                    labelStyle: TextStyle(color: Colors.white70),
                    prefixText: 'R\$ ',
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF10B981))),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: method,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'Forma de Pagamento',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                    DropdownMenuItem(value: 'TRANSFER', child: Text('Transferência Bancária (TED/DOC)')),
                    DropdownMenuItem(value: 'CASH', child: Text('Dinheiro em Mãos')),
                  ],
                  onChanged: (val) {
                    if (val != null) method = val;
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: receiptCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'Comprovante / Chave Pix (opcional)',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: const InputDecoration(
                    labelText: 'Observações / Motivo',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.black,
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final val = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? 0.0;
                      if (val <= 0 || val > (remaining + 0.001)) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Valor inválido ou superior ao saldo restante a repassar.')),
                        );
                        return;
                      }

                      setDialogState(() => isSubmitting = true);
                      final amountCents = (val * 100).round();
                      final idemKey = 'payout_${closingId}_${DateTime.now().millisecondsSinceEpoch}';

                      try {
                        await _api.recordMonthlyCreditPayout(
                          closingId: closingId,
                          amountCents: amountCents,
                          paymentMethod: method,
                          receiptUrl: receiptCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                          idempotencyKey: idemKey,
                        );
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Acerto de comissão mensal registrado com sucesso!'),
                              backgroundColor: Color(0xFF10B981),
                            ),
                          );
                          _loadMonthlyClosings();
                          _loadAll();
                        }
                      } catch (e) {
                        setDialogState(() => isSubmitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Erro ao registrar acerto: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : const Text('Confirmar Quitação', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _showProcessMonthlyClosingDialog() {
    final competences = _getCompetenceOptions().where((c) => c != 'ALL').toList();
    String selectedComp = competences.isNotEmpty ? competences.first : '2026-09';
    List<dynamic> dialogSellers = List.from(_monthlySellersSummary);
    String? selectedSellerId = dialogSellers.isNotEmpty
        ? (dialogSellers.first['sellerId'] ?? dialogSellers.first['id'])?.toString()
        : null;
    final notesCtrl = TextEditingController();
    bool isSubmitting = false;
    bool isLoadingSellers = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          void reloadDialogSellers(String comp) async {
            setDialogState(() => isLoadingSellers = true);
            try {
              final sellers = await _api.getSellersCreditSummary(
                competence: comp,
                context: 'MONTHLY_CLOSING',
              );
              setDialogState(() {
                dialogSellers = sellers;
                if (selectedSellerId != null) {
                  final exists = dialogSellers.any(
                    (s) => (s['sellerId'] ?? s['id'])?.toString() == selectedSellerId,
                  );
                  if (!exists) {
                    selectedSellerId = dialogSellers.isNotEmpty
                        ? (dialogSellers.first['sellerId'] ?? dialogSellers.first['id'])?.toString()
                        : null;
                  }
                } else if (dialogSellers.isNotEmpty) {
                  selectedSellerId = (dialogSellers.first['sellerId'] ?? dialogSellers.first['id'])?.toString();
                }
                isLoadingSellers = false;
              });
            } catch (_) {
              setDialogState(() => isLoadingSellers = false);
            }
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFA855F7)),
            ),
            title: Row(
              children: const [
                Icon(Icons.calendar_month_rounded, color: Color(0xFFA855F7), size: 20),
                SizedBox(width: 8),
                Text('Apuração Manual de Fechamento', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Gera o fechamento formal (10% das parcelas pagas) para uma competência já encerrada.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    value: selectedComp,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: 'Competência (YYYY-MM)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    ),
                    items: competences.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedComp = val);
                        reloadDialogSellers(val);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedSellerId,
                    dropdownColor: const Color(0xFF160D24),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: InputDecoration(
                      labelText: isLoadingSellers ? 'Carregando vendedores...' : 'Vendedor',
                      labelStyle: const TextStyle(color: Colors.white70),
                      enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    ),
                    items: dialogSellers.map((s) => DropdownMenuItem(
                          value: (s['sellerId'] ?? s['id'])?.toString() ?? '',
                          child: Text((s['sellerName'] ?? s['name'])?.toString() ?? 'Vendedor'),
                        )).toList(),
                    onChanged: isLoadingSellers
                        ? null
                        : (val) {
                            if (val != null) setDialogState(() => selectedSellerId = val);
                          },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: 'Observações (opcional)',
                      labelStyle: TextStyle(color: Colors.white70),
                      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Color(0xFF2A1B3D))),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFA855F7),
                  foregroundColor: Colors.white,
                ),
                onPressed: (isSubmitting || selectedSellerId == null)
                    ? null
                    : () async {
                        setDialogState(() => isSubmitting = true);
                        try {
                        await _api.processMonthlyCreditClosing(
                          sellerId: selectedSellerId!,
                          competence: selectedComp,
                          notes: notesCtrl.text.trim(),
                        );
                        if (mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Fechamento mensal apurado com sucesso!'),
                              backgroundColor: Color(0xFF10B981),
                            ),
                          );
                          _loadMonthlyClosings();
                        }
                      } catch (e) {
                        setDialogState(() => isSubmitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Erro ao processar fechamento: $e'), backgroundColor: Colors.red),
                          );
                        }
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Processar Fechamento', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    ),
  );
}

  Future<void> _openMonthlyClosingDetailsModal(String closingId) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF160D24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, scrollCtrl) {
          return FutureBuilder<Map<String, dynamic>>(
            future: _api.getMonthlyCreditClosingDetail(closingId),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator(color: Color(0xFFA855F7)));
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return Center(
                  child: Text('Erro ao carregar detalhes: ${snapshot.error}', style: const TextStyle(color: Color(0xFFEF4444))),
                );
              }

              final closing = snapshot.data!;
              final competence = closing['competence']?.toString() ?? '';
              final sellerName = closing['seller']?['name']?.toString() ?? 'Vendedor';
              final status = closing['status']?.toString() ?? 'CLOSED';

              final base = ((closing['baseAmountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
              final gross = ((closing['grossCommissionCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
              final net = ((closing['netCommissionCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
              final remaining = ((closing['remainingBalanceCents'] as num?)?.toDouble() ?? 0.0) / 100.0;

              final installments = (closing['installments'] as List?) ?? [];
              final payouts = (closing['payouts'] as List?) ?? [];
              final adjustments = (closing['adjustments'] as List?) ?? [];

              return SingleChildScrollView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text('Extrato: $competence', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18)),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: (status == 'PAID' ? const Color(0xFF10B981) : const Color(0xFFEF4444)).withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      status == 'PAID' ? 'QUITADO' : (status == 'PARTIALLY_PAID' ? 'PARCIAL' : 'A PAGAR'),
                                      style: TextStyle(
                                        color: status == 'PAID' ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text('Vendedor: $sellerName', style: TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 13)),
                            ],
                          ),
                        ),
                        IconButton(icon: const Icon(Icons.close, color: Colors.white70), onPressed: () => Navigator.pop(context)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // Resumo
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D0714),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF2A1B3D)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildModalStat('Base Parcelas', currencyFormat.format(base), Colors.white),
                          _buildModalStat('Bruto (10%)', currencyFormat.format(gross), const Color(0xFF38BDF8)),
                          _buildModalStat('Líquido', currencyFormat.format(net), const Color(0xFF10B981)),
                          _buildModalStat('Saldo a Pagar', currencyFormat.format(remaining), remaining > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    // Parcelas que geraram comissão
                    Text('Parcelas Pagas no Período (${installments.length})', style: const TextStyle(color: Color(0xFFA855F7), fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 8),
                    if (installments.isEmpty)
                      const Text('Nenhuma parcela listada.', style: TextStyle(color: Colors.white54, fontSize: 12))
                    else
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF0D0714),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF2A1B3D)),
                        ),
                        child: Column(
                          children: installments.map((inst) {
                            final instNum = inst['installment']?['installmentNumber'] ?? '';
                            final clientName = inst['installment']?['agreement']?['buyerName'] ?? 'Cliente';
                            final paidPrincipal = ((inst['paidPrincipalCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
                            final comm = ((inst['commissionCents'] as num?)?.toDouble() ?? 0.0) / 100.0;

                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: Color(0xFF2A1B3D), width: 0.5)),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text('Parc. $instNum · $clientName', style: const TextStyle(color: Colors.white, fontSize: 12), overflow: TextOverflow.ellipsis),
                                  ),
                                  Text('Base: ${currencyFormat.format(paidPrincipal)}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                                  const SizedBox(width: 8),
                                  Text(currencyFormat.format(comm), style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 12)),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    const SizedBox(height: 20),
                    // Histórico de Quitações / Payouts
                    Text('Histórico de Repasses / Quitações (${payouts.length})', style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 8),
                    if (payouts.isEmpty)
                      const Text('Nenhum repasse registrado ainda.', style: TextStyle(color: Colors.white54, fontSize: 12))
                    else
                      Column(
                        children: payouts.map((p) {
                          final val = ((p['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
                          final date = DateTime.tryParse(p['paidAt'] ?? '');
                          final dateStr = date != null ? dateFormat.format(date) : '';
                          final pMethod = p['paymentMethod'] ?? 'PIX';
                          final rcpt = p['receiptUrl'];

                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0D0714),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF2A1B3D)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(currencyFormat.format(val), style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 13)),
                                    Text('$dateStr · $pMethod ${rcpt != null ? "· Comprovante: $rcpt" : ""}', style: TextStyle(color: Colors.white.withOpacity(0.55), fontSize: 10)),
                                  ],
                                ),
                                const Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 16),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    if (adjustments.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Text('Ajustes e Deduções de Estornos (${adjustments.length})', style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 14)),
                      const SizedBox(height: 8),
                      Column(
                        children: adjustments.map((adj) {
                          final adjVal = ((adj['amountCents'] as num?)?.toDouble() ?? 0.0) / 100.0;
                          final rsn = adj['reason'] ?? 'Estorno';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0D0714),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(rsn, style: const TextStyle(color: Colors.white70, fontSize: 11)),
                                Text('- ${currencyFormat.format(adjVal)}', style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold, fontSize: 12)),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  // ── ETAPA 5 · PAINEL SERASA (SANDBOX ESTRITO E CONFORMIDADE STJ) ───────────

  Future<void> _loadSerasaAgreements() async {
    if (_isLoadingSerasa) return;
    setState(() {
      _isLoadingSerasa = true;
      _serasaErrorMessage = null;
    });

    try {
      final resp = await _api.getSerasaAgreements(
        status: _selectedSerasaStatus == 'ALL' ? null : _selectedSerasaStatus,
        search: _searchController.text.trim().isEmpty ? null : _searchController.text.trim(),
      );
      if (mounted) {
        setState(() {
          _serasaCounts = Map<String, dynamic>.from(resp['counts'] ?? {});
          _serasaItems = List<dynamic>.from(resp['items'] ?? []);
          _serasaSumula359Note = resp['sumula359Note']?.toString() ?? '';
          _serasaSumula548Note = resp['sumula548Note']?.toString() ?? '';
          _isLoadingSerasa = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _serasaErrorMessage = e.toString().replaceFirst('Exception: ', '');
          _isLoadingSerasa = false;
        });
      }
    }
  }

  Color _serasaStatusColor(String status) {
    switch (status) {
      case 'ELEGIVEL':
        return const Color(0xFF38BDF8);
      case 'SOLICITACAO_ENVIADA':
        return const Color(0xFFA855F7);
      case 'EM_ANDAMENTO':
        return const Color(0xFFF59E0B);
      case 'NEGATIVACAO_CONFIRMADA':
        return const Color(0xFFEF4444);
      case 'RECUSA':
        return const Color(0xFFFB7185);
      case 'CANCELAMENTO':
        return const Color(0xFF10B981);
      case 'PAGAMENTO_REGISTRADO_COMUNICACAO_PENDENTE':
        return const Color(0xFFF97316);
      default:
        return Colors.white54;
    }
  }

  String _serasaStatusShortLabel(String status) {
    switch (status) {
      case 'ALL':
        return 'Todos';
      case 'ELEGIVEL':
        return 'Elegível (30d+)';
      case 'SOLICITACAO_ENVIADA':
        return 'Solicitação Enviada';
      case 'EM_ANDAMENTO':
        return 'Em Andamento';
      case 'NEGATIVACAO_CONFIRMADA':
        return 'Negativado';
      case 'RECUSA':
        return 'Recusa';
      case 'CANCELAMENTO':
        return 'Cancelamento / Baixa';
      case 'PAGAMENTO_REGISTRADO_COMUNICACAO_PENDENTE':
        return 'Baixa Pendente';
      case 'INELEGIVEL':
        return 'Inelegível';
      default:
        return status;
    }
  }

  Widget _buildSerasaTab() {
    const filterStates = [
      'ALL',
      'ELEGIVEL',
      'SOLICITACAO_ENVIADA',
      'EM_ANDAMENTO',
      'NEGATIVACAO_CONFIRMADA',
      'RECUSA',
      'CANCELAMENTO',
      'PAGAMENTO_REGISTRADO_COMUNICACAO_PENDENTE',
    ];

    return RefreshIndicator(
      color: const Color(0xFFA855F7),
      backgroundColor: const Color(0xFF160D24),
      onRefresh: _loadSerasaAgreements,
      child: _isLoadingSerasa && _serasaItems.isEmpty
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFA855F7)))
          : SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF160D24),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.55)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: const [
                            Icon(Icons.shield_rounded, color: Color(0xFFA855F7), size: 20),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'SERASA · SANDBOX BLOQUEADO PARA PRODUÇÃO (LIVE)',
                                style: TextStyle(
                                  color: Color(0xFFA855F7),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _serasaSumula359Note.isNotEmpty
                              ? _serasaSumula359Note
                              : 'Súmula 359 STJ: comunicação prévia mantida pelo birô antes da inscrição.',
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _serasaSumula548Note.isNotEmpty
                              ? _serasaSumula548Note
                              : 'Súmula 548 STJ: exclusão automática em até 5 dias úteis após quitação ou renegociação.',
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filterStates.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final st = filterStates[idx];
                        final selected = _selectedSerasaStatus == st;
                        final count = st == 'ALL' ? _serasaItems.length : (_serasaCounts[st] ?? 0);
                        return ChoiceChip(
                          label: Text(
                            st == 'ALL'
                                ? _serasaStatusShortLabel(st)
                                : '${_serasaStatusShortLabel(st)} ($count)',
                            style: TextStyle(
                              color: selected ? Colors.white : Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          selected: selected,
                          selectedColor: const Color(0xFFA855F7),
                          backgroundColor: const Color(0xFF160D24),
                          side: BorderSide(
                            color: selected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D),
                          ),
                          onSelected: (_) {
                            setState(() => _selectedSerasaStatus = st);
                            _loadSerasaAgreements();
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_serasaErrorMessage != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF160D24),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.6)),
                      ),
                      child: Text(
                        _serasaErrorMessage!,
                        style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12),
                      ),
                    )
                  else if (_serasaItems.isEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: const Color(0xFF160D24),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF2A1B3D)),
                      ),
                      child: const Center(
                        child: Text(
                          'Nenhum contrato encontrado para este filtro do Serasa.',
                          style: TextStyle(color: Colors.white60, fontSize: 13),
                        ),
                      ),
                    )
                  else
                    Column(
                      children: _serasaItems.map((item) => _buildSerasaAgreementCard(item)).toList(),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _buildSerasaAgreementCard(Map<String, dynamic> item) {
    final agreementId = item['agreementId']?.toString() ?? '';
    final status = item['effectiveSerasaStatus']?.toString() ?? 'INELEGIVEL';
    final statusColor = _serasaStatusColor(status);
    final eligibility = Map<String, dynamic>.from(item['eligibility'] ?? {});
    final latest = item['latestRecord'] != null
        ? Map<String, dynamic>.from(item['latestRecord'])
        : null;
    final overdueCents = (eligibility['overdue30PlusAmountCents'] as num?)?.toInt() ?? 0;
    final lumoraBalanceCents = (eligibility['lumoraLedgerBalanceCents'] as num?)?.toInt() ?? 0;
    final maxOverdueDays = (eligibility['maxOverdueDays'] as num?)?.toInt() ?? 0;
    final reasons = List<dynamic>.from(eligibility['reasons'] ?? []);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withOpacity(0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item['buyerName']?.toString() ?? 'Comprador',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'CPF: ${item['buyerCpf'] ?? '-'} • Ficha: ${item['fichaCode'] ?? '-'}',
                      style: const TextStyle(color: Colors.white60, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withOpacity(0.7)),
                ),
                child: Text(
                  _serasaStatusShortLabel(status),
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Atraso máx: $maxOverdueDays dias',
                  style: TextStyle(
                    color: maxOverdueDays >= 30 ? const Color(0xFF38BDF8) : Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  'Vencido 30d+: ${currencyFormat.format(overdueCents / 100.0)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Saldo Razão Lumora: ${currencyFormat.format(lumoraBalanceCents / 100.0)}',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          if (latest != null && latest['protocolNumber'] != null) ...[
            const SizedBox(height: 6),
            Text(
              'Protocolo Sandbox: ${latest['protocolNumber']}',
              style: const TextStyle(color: Color(0xFFA855F7), fontSize: 11),
            ),
          ],
          if (latest != null && latest['legalRemovalDeadlineAt'] != null) ...[
            const SizedBox(height: 4),
            Text(
              'Prazo Legal Baixa (Súmula 548 STJ): ${_formatIsoDate(latest['legalRemovalDeadlineAt'])}',
              style: const TextStyle(color: Color(0xFF10B981), fontSize: 11),
            ),
          ],
          if (reasons.isNotEmpty && latest == null) ...[
            const SizedBox(height: 8),
            Text(
              reasons.first.toString(),
              style: const TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.policy_rounded, size: 17),
              label: const Text('Inspecionar Dupla Conferência / Operar Serasa'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () {
                if (agreementId.isNotEmpty) {
                  _showSerasaControlModal(agreementId);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  String _formatIsoDate(dynamic raw) {
    if (raw == null) return '-';
    try {
      return dateFormat.format(DateTime.parse(raw.toString()).toLocal());
    } catch (_) {
      return raw.toString();
    }
  }

  Future<void> _showSerasaControlModal(String agreementId) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D0714),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (modalCtx) {
        return _SerasaControlSheet(
          agreementId: agreementId,
          api: _api,
          currencyFormat: currencyFormat,
          dateFormat: dateFormat,
          statusColorBuilder: _serasaStatusColor,
          statusLabelBuilder: _serasaStatusShortLabel,
          onUpdated: () {
            _loadSerasaAgreements();
          },
        );
      },
    );
  }
}

class _SerasaControlSheet extends StatefulWidget {
  final String agreementId;
  final ApiService api;
  final NumberFormat currencyFormat;
  final DateFormat dateFormat;
  final Color Function(String) statusColorBuilder;
  final String Function(String) statusLabelBuilder;
  final VoidCallback onUpdated;

  const _SerasaControlSheet({
    required this.agreementId,
    required this.api,
    required this.currencyFormat,
    required this.dateFormat,
    required this.statusColorBuilder,
    required this.statusLabelBuilder,
    required this.onUpdated,
  });

  @override
  State<_SerasaControlSheet> createState() => _SerasaControlSheetState();
}

class _SerasaControlSheetState extends State<_SerasaControlSheet> {
  bool _loading = true;
  bool _submitting = false;
  String? _error;
  Map<String, dynamic>? _detail;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await widget.api.getAgreementSerasaStatus(widget.agreementId);
      if (mounted) {
        setState(() {
          _detail = resp;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<String?> _askReasonDialog(String title, String hint, {String defaultText = ''}) async {
    final ctrl = TextEditingController(text: defaultText);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Colors.white38, fontSize: 12),
            filled: true,
            fillColor: const Color(0xFF0D0714),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: Colors.white60)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFA855F7)),
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.length < 5) return;
              Navigator.pop(ctx, v);
            },
            child: const Text('Confirmar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _requestNegativation() async {
    final reason = await _askReasonDialog(
      'Solicitar Negativação Serasa (Sandbox)',
      'Descreva a justificativa auditada (mín. 5 caracteres)...',
      defaultText: 'Inadimplência superior a 30 dias após dupla conferência de saldo.',
    );
    if (reason == null) return;

    setState(() => _submitting = true);
    try {
      await widget.api.requestAgreementSerasaNegativation(
        widget.agreementId,
        reason: reason,
      );
      widget.onUpdated();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Solicitação Serasa (Sandbox) registrada com auditoria.'),
            backgroundColor: Color(0xFFA855F7),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _transitionRecord(String recordId, String targetStatus, String title) async {
    final reason = await _askReasonDialog(
      title,
      'Informe o motivo auditado desta transição (mín. 5 caracteres)...',
      defaultText: targetStatus == 'CANCELAMENTO'
          ? 'Solicitação de baixa/cancelamento pelo Administrador (Súmula 548 STJ).'
          : 'Atualização administrativa de andamento no birô (Sandbox).',
    );
    if (reason == null) return;

    setState(() => _submitting = true);
    try {
      await widget.api.transitionSerasaRecord(
        widget.agreementId,
        recordId,
        targetStatus: targetStatus,
        reason: reason,
      );
      widget.onUpdated();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _retryRemoval(String recordId) async {
    setState(() => _submitting = true);
    try {
      await widget.api.retrySerasaRemoval(
        widget.agreementId,
        recordId,
        reason: 'Reprocessamento idempotente da exclusão Serasa (Súmula 548 STJ).',
      );
      widget.onUpdated();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Comunicação de baixa Serasa reprocessada.'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final eligibility = detail != null ? Map<String, dynamic>.from(detail['eligibility'] ?? {}) : {};
    final dualBalance = detail != null ? Map<String, dynamic>.from(detail['dualBalance'] ?? {}) : {};
    final asaasDual = dualBalance['asaas'] != null
        ? Map<String, dynamic>.from(dualBalance['asaas'])
        : <String, dynamic>{};
    final latest = detail?['latestRecord'] != null
        ? Map<String, dynamic>.from(detail!['latestRecord'])
        : null;
    final effectiveStatus = detail?['effectiveSerasaStatus']?.toString() ?? 'INELEGIVEL';
    final statusColor = widget.statusColorBuilder(effectiveStatus);
    final reasons = List<dynamic>.from(eligibility['reasons'] ?? []);
    final blockCodes = List<dynamic>.from(eligibility['blockCodes'] ?? []);
    final int minOverdueDays = (eligibility['minOverdueDays'] as num?)?.toInt() ??
        (detail?['daysToSerasaEligible'] as num?)?.toInt() ??
        30;
    final int maxOverdueDays = (eligibility['maxOverdueDays'] as num?)?.toInt() ?? 0;
    final int missingOverdueDays = (eligibility['daysRemainingForEligibility'] as num?)?.toInt() ??
        (minOverdueDays - maxOverdueDays).clamp(0, 9999);
    final bool isIneligibleByDays = blockCodes.contains('MIN_30_DAYS_OVERDUE_NOT_MET') ||
        (effectiveStatus == 'INELEGIVEL' && missingOverdueDays > 0);
    final bool canRequestNew = (eligibility['eligible'] == true) &&
        (eligibility['hasActiveNegativation'] != true) &&
        !_submitting;

    return Padding(
      padding: EdgeInsets.only(
        left: 18,
        right: 18,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(40),
                child: Center(child: CircularProgressIndicator(color: Color(0xFFA855F7))),
              )
            : _error != null
                ? Text(_error!, style: const TextStyle(color: Color(0xFFEF4444)))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.gavel_rounded, color: Color(0xFFA855F7)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Serasa (Sandbox) · ${detail?['buyerName'] ?? ''}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white60),
                            onPressed: () => Navigator.pop(context),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: statusColor.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: statusColor.withOpacity(0.6)),
                        ),
                        child: Text(
                          'Estado atual: ${widget.statusLabelBuilder(effectiveStatus)} ($effectiveStatus)',
                          style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFA855F7).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.35)),
                        ),
                        child: const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline_rounded, size: 16, color: Color(0xFFD8B4FE)),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Envio assistido pelo Admin: a inclusão no Serasa nunca ocorre sozinha. Já a baixa/exclusão após quitação integral ou renegociação é disparada automaticamente (Súmula 548 STJ).',
                                style: TextStyle(color: Color(0xFFE9D5FF), fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (effectiveStatus == 'INELEGIVEL' || eligibility['eligible'] != true) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withOpacity(0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.hourglass_bottom_rounded, size: 16, color: Color(0xFFFBBF24)),
                                  SizedBox(width: 6),
                                  Text(
                                    'Por que este contrato está Inelegível?',
                                    style: TextStyle(
                                      color: Color(0xFFFBBF24),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (isIneligibleByDays && missingOverdueDays > 0)
                                Text(
                                  'Faltam $missingOverdueDays ${missingOverdueDays == 1 ? "dia" : "dias"} para atingir o mínimo configurado de $minOverdueDays dias de atraso — ajustável em Configurações da Empresa.',
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                                )
                              else if (reasons.isNotEmpty)
                                Text(
                                  reasons.first.toString(),
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5),
                                ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF160D24),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF2A1B3D)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Dupla Conferência de Saldo e Critérios',
                              style: TextStyle(
                                color: Color(0xFFA855F7),
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Livro-razão Lumora: ${widget.currencyFormat.format(((eligibility['lumoraLedgerBalanceCents'] as num?)?.toDouble() ?? 0) / 100.0)}',
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            Text(
                              'Asaas Sandbox (${asaasDual['mode'] ?? 'SANDBOX'}): ${asaasDual['asaasVerifiedBalanceCents'] != null ? widget.currencyFormat.format(((asaasDual['asaasVerifiedBalanceCents'] as num).toDouble()) / 100.0) : 'Indisponível / Bloqueado'}',
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            Text(
                              'Parcelas 30d+ em aberto: ${eligibility['overdue30PlusInstallmentsCount'] ?? 0} (${widget.currencyFormat.format(((eligibility['overdue30PlusAmountCents'] as num?)?.toDouble() ?? 0) / 100.0)})',
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            if (dualBalance['passed'] != true && dualBalance['blockMessage'] != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Bloqueio Dupla Conferência: ${dualBalance['blockMessage']}',
                                style: const TextStyle(color: Color(0xFFEF4444), fontSize: 11),
                              ),
                            ],
                            for (final r in reasons) ...[
                              const SizedBox(height: 4),
                              Text('• $r', style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11)),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (canRequestNew && (dualBalance['passed'] == true))
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.send_rounded),
                            label: const Text('Enviar Solicitação de Negativação (Sandbox)'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFA855F7),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                            ),
                            onPressed: _requestNegativation,
                          ),
                        ),
                      if (latest != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF160D24),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: statusColor.withOpacity(0.5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Registro #${latest['protocolNumber'] ?? latest['id']}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Comunicação Prévia (Súmula 359 STJ): ${latest['priorNotificationResponsible'] ?? 'BUREAU_MANTENEDOR'}',
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                              if (latest['lastCommunicationError'] != null)
                                Text(
                                  'Erro de comunicação: ${latest['lastCommunicationError']}',
                                  style: const TextStyle(color: Color(0xFFF97316), fontSize: 11),
                                ),
                              const SizedBox(height: 10),
                              if (latest['status'] == 'SOLICITACAO_ENVIADA' && !_submitting)
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'EM_ANDAMENTO',
                                        'Marcar Em Andamento (Súmula 359 STJ)',
                                      ),
                                      child: const Text('Em Andamento', style: TextStyle(color: Color(0xFFF59E0B))),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'RECUSA',
                                        'Registrar Recusa do Birô',
                                      ),
                                      child: const Text('Recusa', style: TextStyle(color: Color(0xFFFB7185))),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'CANCELAMENTO',
                                        'Solicitar Cancelamento / Baixa (Súmula 548 STJ)',
                                      ),
                                      child: const Text('Cancelar / Baixar', style: TextStyle(color: Color(0xFF10B981))),
                                    ),
                                  ],
                                ),
                              if (latest['status'] == 'EM_ANDAMENTO' && !_submitting)
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'NEGATIVACAO_CONFIRMADA',
                                        'Confirmar Negativação após Prazo Legal',
                                      ),
                                      child: const Text('Confirmar Negativação', style: TextStyle(color: Color(0xFFEF4444))),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'RECUSA',
                                        'Registrar Recusa do Birô',
                                      ),
                                      child: const Text('Recusa', style: TextStyle(color: Color(0xFFFB7185))),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => _transitionRecord(
                                        latest['id'].toString(),
                                        'CANCELAMENTO',
                                        'Solicitar Cancelamento / Baixa (Súmula 548 STJ)',
                                      ),
                                      child: const Text('Cancelar / Baixar', style: TextStyle(color: Color(0xFF10B981))),
                                    ),
                                  ],
                                ),
                              if (latest['status'] == 'NEGATIVACAO_CONFIRMADA' && !_submitting)
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                                  onPressed: () => _transitionRecord(
                                    latest['id'].toString(),
                                    'CANCELAMENTO',
                                    'Solicitar Exclusão / Baixa Serasa (Súmula 548 STJ)',
                                  ),
                                  child: const Text('Solicitar Baixa / Cancelamento', style: TextStyle(color: Colors.white)),
                                ),
                              if (latest['status'] == 'PAGAMENTO_REGISTRADO_COMUNICACAO_PENDENTE' && !_submitting)
                                ElevatedButton.icon(
                                  icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF97316)),
                                  onPressed: () => _retryRemoval(latest['id'].toString()),
                                  label: const Text(
                                    'Reprocessar Comunicação de Baixa Pendente',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
      ),
    );
  }
}
