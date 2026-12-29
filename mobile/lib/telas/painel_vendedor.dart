import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'tela_configuracoes.dart';
import 'tela_detalhes_cliente_vendedor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/ui_helpers.dart';
import '../servicos/servico_sincronizacao.dart';

import 'package:mobile_scanner/mobile_scanner.dart';
import '../servicos/servico_api.dart';
import '../utils/km_request_dialog.dart';
import '../widgets/led_button.dart';
import '../widgets/led_card.dart';
import 'tela_agenda.dart';
import 'tela_cadastro_custos.dart';
import 'tela_sincronizacao.dart';
import 'tela_carteira_crediario_vendedor.dart';
import 'tela_meus_vales.dart';
import 'tela_extrato_mensal_vendedor.dart';
import 'tela_arquivo_pdfs_365d.dart';
import '../utils/lumora_theme.dart';
import '../widgets/transfer_capas_dialog.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';

double normalizeCommissionPercentage(dynamic rate, dynamic percentage) {
  final raw = rate is num
      ? rate.toDouble()
      : (percentage is num ? percentage.toDouble() : 0.0);
  return raw <= 1.0 ? raw * 100 : raw;
}

class SellerDashboard extends StatefulWidget {
  const SellerDashboard({super.key});

  @override
  State<SellerDashboard> createState() => _SellerDashboardState();
}

class _SellerDashboardState extends State<SellerDashboard>
    with SingleTickerProviderStateMixin {
  final _codeController = TextEditingController();
  final _filterController = TextEditingController();
  String _searchQuery = '';
  bool _searched = false;
  bool _isManager = false; // Flag para Vendedor Gerente (Carregada via SharedPreferences)
  
  String _userName = '';
  String _greeting = 'Olá';
  String _verse = '';
  List<Map<String, dynamic>> _sellerClients = [];
  List<dynamic> _personalAppointments = [];
  // ignore: unused_field
  bool _isLoadingClients = true;
  
  // Variáveis para a Agenda no Painel
  // ignore: unused_field
  DateTime _selectedAgendaMonth = DateTime.now();
  // ignore: unused_field
  DateTime _selectedAgendaDay = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  // Variáveis para Distribuição de Equipe e Trocas
  Map<String, dynamic>? _selectedSellerForTransfer;
  List<Map<String, dynamic>> _companySellers = [];
  final Set<String> _selectedClientIds = {};

  Map<String, dynamic>? _foundClient;
  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  // ignore: unused_field
  final DateTime _selectedDate = DateTime.now();

  int _unreadNotifs = 0;
  // ignore: unused_field
  bool _isQuickMenuOpen = false; // Proteção contra duplo clique no menu de ações
  bool _atendidasExpanded = false; // Controle da seção recolhida de fichas atendidas
  bool _hideHistoryAfterCityClosing = false; // Oculta histórico subsequente após concluir Fechamento da Cidade

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _fadeAnim =
        CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _animController.forward();
    _fetchUnreadNotifications();
    _checkManagerRole();
    _loadUserData();
    _fetchClients();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      KmRequestHelper.checkKmRequests(context);
    });
  }

  Future<void> _loadUserData() async {
    final name = await UIHelpers.getUserName();
    final quote = await ApiService().getDailyQuote();
    if (mounted) {
      setState(() {
        _userName = name;
        _greeting = UIHelpers.getGreeting();
        _verse = quote.isNotEmpty ? quote : '"A persistência realiza o impossível." - Provérbio Chinês';
      });
    }
  }

  Future<void> _fetchTeamSellers() async {
    try {
      final users = await ApiService().getCompanyUsers();
      final currentUserId = await UIHelpers.getUserId();
      final sellers = List<Map<String, dynamic>>.from(
        users.where((u) {
          final isNotSelf = currentUserId == null || u['id'] != currentUserId;
          return isNotSelf;
        })
      );
      if (mounted) {
        setState(() {
          _companySellers = sellers.isNotEmpty ? sellers : List<Map<String, dynamic>>.from(users);
        });
      }
    } catch (e) {
      debugPrint('Erro ao buscar vendedores da equipe: $e');
    }
  }

  Future<void> _fetchClients() async {
    try {
      final clients = await ApiService().getClientsBySeller();
      final userId = await UIHelpers.getUserId();
      final now = DateTime.now();
      final startOfToday = DateTime(now.year, now.month, now.day);
      final fromWindow = startOfToday.subtract(const Duration(days: 4));
      final appointments = userId != null ? await ApiService().getUnifiedAppointments(userId, from: fromWindow) : [];
      if (mounted) {
        final nextClients = List<Map<String, dynamic>>.from(clients);
        final hasOpenClients = nextClients.any((c) => c['cityClosedAt'] == null);
        setState(() {
          _sellerClients = nextClients;
          _personalAppointments = appointments;
          _isLoadingClients = false;
          if (hasOpenClients) {
            _hideHistoryAfterCityClosing = false;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingClients = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro ao buscar fichas/agendamentos: $e')));
      }
    }
  }

  Future<void> _checkManagerRole() async {
    final prefs = await SharedPreferences.getInstance();
    final role = prefs.getString('user_role');
    if ((role == 'SELLER_MANAGER' || role == 'SUPER_ADMIN' || role == 'COMPANY_ADMIN' || role == 'ADMIN') && mounted) {
      setState(() {
        _isManager = true;
      });
    }
    await _fetchTeamSellers();
  }

  Future<void> _fetchUnreadNotifications() async {
    try {
      final api = ApiService();
      final notifs = await api.getNotifications();
      if (mounted) setState(() => _unreadNotifs = notifs.length);
    } catch (e) {
      debugPrint('Error fetching notifications: $e');
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _filterController.dispose();
    _animController.dispose();
    super.dispose();
  }

  void _filterClientList(String query) {
    setState(() {
      _searchQuery = query;
    });
  }

  void _searchClient() async {
    final query = _codeController.text.trim();
    if (query.isEmpty) return;
    final upperQuery = query.toUpperCase();

    // 1. Tenta correspondência exata na lista do próprio vendedor
    final localMatch = _sellerClients.firstWhere(
      (c) {
        final seq = (c['sequenceNumber'] ?? '').toString().trim().toUpperCase();
        final vis = (c['visibleCode'] ?? '').toString().trim().toUpperCase();
        final uid = (c['uuid'] ?? '').toString().trim().toUpperCase();
        final cid = (c['id'] ?? '').toString().trim().toUpperCase();
        return seq == upperQuery || vis == upperQuery || uid == upperQuery || cid == upperQuery;
      },
      orElse: () => {},
    );

    if (localMatch.isNotEmpty) {
      setState(() {
        _searched = true;
        _foundClient = localMatch;
      });
      _openClientDetail(localMatch);
      return;
    }

    // 2. Consulta ao backend para busca por código, criança ou responsável
    try {
      final results = await ApiService().searchBooks(query);
      if (!mounted) return;

      if (results.isNotEmpty) {
        _showSearchResultsDialog(results, query);
      } else {
        setState(() {
          _searched = true;
          _foundClient = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Nenhuma ficha encontrada para "$query".'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      // 3. Fallback para cache local offline se a rede falhar
      final offlineMatches = _sellerClients.where((c) {
        final name = (c['name'] ?? '').toString().toLowerCase();
        final contact = (c['mainContact'] ?? '').toString().toLowerCase();
        final seq = (c['sequenceNumber'] ?? '').toString().toLowerCase();
        final vis = (c['visibleCode'] ?? '').toString().toLowerCase();
        final q = query.toLowerCase();
        return name.contains(q) || contact.contains(q) || seq.contains(q) || vis.contains(q);
      }).toList();

      if (offlineMatches.isNotEmpty && mounted) {
        _showSearchResultsDialog(offlineMatches, query, isOffline: true);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro na busca: $e')),
        );
      }
    }
  }

  void _showSearchResultsDialog(List<dynamic> results, String query, {bool isOffline = false}) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2535),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.search, color: Color(0xFF4FC3F7)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Resultados para "$query"',
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isOffline)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.orange.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.orange.withOpacity(0.4)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline, color: Colors.orange, size: 16),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Informação salva localmente (offline), possivelmente desatualizada.',
                          style: TextStyle(color: Colors.orange, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: results.length,
                  separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (ctx, i) {
                    final item = results[i];
                    final code = item['visibleCode'] ?? item['sequenceNumber'] ?? 'S/N';
                    final clientName = item['name'] ?? 'Cliente não informado';
                    final childrenStr = item['childrenNames']?.toString().isNotEmpty == true
                        ? item['childrenNames']
                        : UIHelpers.formatChildren(item['children'] as List?);
                    final childrenLabel = (item['children'] is List && (item['children'] as List).length > 1)
                        ? 'Crianças'
                        : 'Criança';
                    final contact = item['mainContact'] ?? 'Não informado';
                    final city = item['city'] ?? 'Sem cidade';
                    final batch = item['batchName'] ?? 'Sem lote';
                    final custodian = item['currentCustodian'] ?? (item['assignedSeller'] != null ? 'Com vendedor: ${item['assignedSeller']['name']}' : 'No Estoque');

                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      title: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4FC3F7).withOpacity(0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFF4FC3F7).withOpacity(0.5)),
                            ),
                            child: Text(
                              code.toString(),
                              style: const TextStyle(
                                color: Color(0xFF4FC3F7),
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                                fontSize: 11,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              clientName.toString(),
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('$childrenLabel: ${childrenStr.isEmpty ? "Não cadastrada" : childrenStr} · Resp: $contact', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                            const SizedBox(height: 2),
                            Text('Cidade: $city · Lote: $batch', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                            const SizedBox(height: 2),
                            Text('Situação: $custodian', style: const TextStyle(color: Color(0xFF81C784), fontWeight: FontWeight.w600, fontSize: 11)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar', style: TextStyle(color: Color(0xFF4FC3F7))),
          ),
        ],
      ),
    );
  }

  void _openClientDetail(Map<String, dynamic> client) async {
    final result = await Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (_, __, ___) =>
            SellerClientDetailScreen(clientData: client),
        transitionsBuilder: (_, anim, __, child) => SlideTransition(
          position:
              Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                  .animate(
                      CurvedAnimation(parent: anim, curve: Curves.easeOut)),
          child: child,
        ),
        transitionDuration: const Duration(milliseconds: 350),
      ),
    );

    if (result != null &&
        result is Map &&
        (result['saleSuccess'] == true || result['nonSaleSuccess'] == true)) {
      await _fetchClients();
      if (mounted) {
        final isNonSale = result['nonSaleSuccess'] == true;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle_rounded,
                    color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    result['message']?.toString() ??
                        (isNonSale
                            ? 'Não-venda registrada com sucesso'
                            : 'Venda registrada com sucesso'),
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            backgroundColor: isNonSale
                ? const Color(0xFFE65100)
                : const Color(0xFF2E7D32),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } else {
      await _fetchClients();
    }
  }

  List<Map<String, dynamic>> get _filteredClients {
    final activeClients = _sellerClients.where((c) => c['cityClosedAt'] == null).toList();
    if (_searchQuery.isEmpty) return activeClients;
    final q = _searchQuery.toLowerCase();
    return activeClients.where((c) {
      final name = ((c['name'] as String?) ?? '').toLowerCase();
      final seq = ((c['sequenceNumber'] as String?) ?? '').toLowerCase();
      final vis = ((c['visibleCode'] as String?) ?? '').toLowerCase();
      final uid = ((c['uuid'] as String?) ?? '').toLowerCase();
      final city = ((c['city'] as String?) ?? '').toLowerCase();
      return name.contains(q) ||
          seq.contains(q) ||
          vis.contains(q) ||
          uid.contains(q) ||
          city.contains(q);
    }).toList();
  }

  void _showFechamentoCidadeDialog() async {
    // 1. Verificar conectividade e fila offline pendente
    final syncService = Provider.of<SyncService>(context, listen: false);
    final syncables = syncService.syncableRequests;
    final legacys = syncService.legacyRequests;

    if (syncables.isNotEmpty || legacys.isNotEmpty) {
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: const Color(0xFF1A2535),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(
                syncables.isNotEmpty ? Icons.sync_problem_rounded : Icons.warning_amber_rounded,
                color: Colors.orangeAccent,
              ),
              const SizedBox(width: 8),
              const Text(
                'Operações Pendentes',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (syncables.isNotEmpty) ...[
                Text(
                  'Você possui ${syncables.length} operação(ões) com comprovante aguardando sincronização com a internet.',
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 8),
              ],
              if (legacys.isNotEmpty) ...[
                Text(
                  'Você possui ${legacys.length} registro(s) antigo(s) sem foto de comprovante neste aparelho. Eles não podem ser enviados automaticamente e exigem reconciliação ou remoção.',
                  style: const TextStyle(color: Colors.amber),
                ),
                const SizedBox(height: 8),
              ],
              const Text(
                'Abra a tela de Envios Pendentes para verificar e gerenciar suas pendências.',
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fechar', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4FC3F7),
                foregroundColor: Colors.black,
              ),
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncScreen()));
              },
              child: const Text('Ver Envios Pendentes', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      return;
    }

    bool isLoadingPreviews = true;
    bool isSubmitting = false;
    List<Map<String, dynamic>> previews = [];
    String? loadError;
    final Set<String> selectedCities = {};

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void loadPreviews() async {
              setDialogState(() {
                isLoadingPreviews = true;
                loadError = null;
              });
              try {
                final list = await ApiService().getCitiesClosingPreview();
                final openOnly = list
                    .where((p) => p['isAlreadyClosed'] != true)
                    .toList();
                if (context.mounted) {
                  setDialogState(() {
                    previews = openOnly;
                    isLoadingPreviews = false;
                    for (final p in openOnly) {
                      final canClose = p['canClose'] == true;
                      if (canClose) {
                        selectedCities.add(p['city'].toString());
                      }
                    }
                  });
                }
              } catch (e) {
                if (context.mounted) {
                  setDialogState(() {
                    loadError = e.toString().replaceAll('Exception: ', '');
                    isLoadingPreviews = false;
                  });
                }
              }
            }

            if (isLoadingPreviews && previews.isEmpty && loadError == null) {
              loadPreviews();
            }

            return AlertDialog(
              backgroundColor: const Color(0xFF1A2535),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.location_city_rounded, color: Color(0xFF4FC3F7)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Fechamento de Cidades',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isLoadingPreviews) ...[
                        const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator(color: Color(0xFF4FC3F7)),
                          ),
                        ),
                      ] else if (loadError != null) ...[
                        Text('Erro ao carregar cidades: $loadError',
                            style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                        const SizedBox(height: 8),
                        TextButton(onPressed: loadPreviews, child: const Text('Tentar novamente')),
                      ] else if (previews.isEmpty) ...[
                        const Text('Nenhuma cidade em aberto para fechamento.',
                            style: TextStyle(color: Colors.white70, fontSize: 13)),
                      ] else ...[
                        const Text(
                          'Selecione as cidades que deseja encerrar:',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                        const SizedBox(height: 12),
                        ...previews.map((preview) {
                          final cityName = preview['city']?.toString() ?? 'Cidade';
                          final canClose = preview['canClose'] == true;
                          final isAlreadyClosed = preview['isAlreadyClosed'] == true;
                          final pendingReceipts = preview['pendingReceiptsCount'] ?? 0;
                          final pendingCount = preview['pendingCount'] ?? 0;
                          final nonSaleCount = preview['nonSaleCount'] ?? 0;
                          final soldCount = preview['soldCount'] ?? 0;
                          final totalCount = preview['totalCount'] ?? (preview['totalClients'] ?? 0);
                          final totalSalesVal = (preview['totalSalesValue'] is num)
                              ? (preview['totalSalesValue'] as num).toDouble()
                              : (double.tryParse(preview['totalSalesValue']?.toString() ?? '0') ?? 0.0);
                          final isChecked = selectedCities.contains(cityName);
                          final pendingClientsList = (preview['pendingClients'] as List?) ?? [];

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isAlreadyClosed
                                  ? Colors.white.withOpacity(0.02)
                                  : (canClose
                                      ? (isChecked
                                          ? const Color(0xFF4FC3F7).withOpacity(0.08)
                                          : Colors.white.withOpacity(0.04))
                                      : Colors.redAccent.withOpacity(0.06)),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isAlreadyClosed
                                    ? Colors.white10
                                    : (canClose
                                        ? (isChecked ? const Color(0xFF4FC3F7) : Colors.white12)
                                        : Colors.redAccent.withOpacity(0.4)),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Checkbox(
                                      value: isChecked,
                                      activeColor: const Color(0xFF4FC3F7),
                                      checkColor: Colors.black,
                                      onChanged: (!canClose || isAlreadyClosed || isSubmitting)
                                          ? null
                                          : (val) {
                                              setDialogState(() {
                                                if (val == true) {
                                                  selectedCities.add(cityName);
                                                } else {
                                                  selectedCities.remove(cityName);
                                                }
                                              });
                                            },
                                    ),
                                    Expanded(
                                      child: Text(
                                        cityName,
                                        style: TextStyle(
                                          color: isAlreadyClosed
                                              ? Colors.white38
                                              : (canClose ? Colors.white : Colors.redAccent),
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                    if (isAlreadyClosed)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.amber.withOpacity(0.2),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: const Text('Já Fechada',
                                            style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Total: $totalCount', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                                    Text('Vendidas: $soldCount', style: const TextStyle(color: Color(0xFF00E676), fontSize: 11, fontWeight: FontWeight.bold)),
                                    Text('Não Venda: $nonSaleCount', style: const TextStyle(color: Color(0xFFFFB74D), fontSize: 11)),
                                    Text('Pendentes: $pendingCount', style: const TextStyle(color: Color(0xFF40C4FF), fontSize: 11)),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Total Vendido: R\$ ${totalSalesVal.toStringAsFixed(2)}',
                                        style: const TextStyle(color: Color(0xFF00E676), fontSize: 12, fontWeight: FontWeight.bold)),
                                    if (pendingReceipts > 0)
                                      Text('Comprovantes: $pendingReceipts pend.',
                                          style: const TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                if (!canClose && !isAlreadyClosed) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.redAccent.withOpacity(0.12),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: Colors.redAccent.withOpacity(0.3)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.error_outline, color: Colors.redAccent, size: 14),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            preview['blockReason']?.toString() ?? 'Existem vendas pendentes de comprovante.',
                                            style: const TextStyle(color: Colors.redAccent, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (pendingClientsList.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: TextButton.icon(
                                        onPressed: () {
                                          _mostrarDialogPendenciasCidade(dialogContext, cityName, pendingClientsList);
                                        },
                                        icon: const Icon(Icons.receipt_long, size: 14, color: Color(0xFF4FC3F7)),
                                        label: Text('Ver pendências (${pendingClientsList.length})',
                                            style: const TextStyle(color: Color(0xFF4FC3F7), fontSize: 11, fontWeight: FontWeight.bold)),
                                      ),
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(dialogContext),
                  child: const Text('Cancelar', style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton.icon(
                  onPressed: (isSubmitting || isLoadingPreviews || selectedCities.isEmpty)
                      ? null
                      : () async {
                          setDialogState(() => isSubmitting = true);
                          try {
                            await ApiService().closeMultipleCities(selectedCities.toList());
                            if (dialogContext.mounted) {
                              Navigator.pop(dialogContext);
                            }
                            if (mounted) {
                              setState(() {
                                _atendidasExpanded = false;
                                _hideHistoryAfterCityClosing = true;
                              });
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('${selectedCities.length} cidade(s) encerrada(s) com sucesso!'),
                                  backgroundColor: Colors.green,
                                ),
                              );
                              await _fetchClients();
                            }
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Erro no fechamento: ${e.toString().replaceAll("Exception: ", "")}'),
                                  backgroundColor: Colors.red,
                                ),
                              );
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00E5FF),
                    foregroundColor: const Color(0xFF0A141E),
                    disabledBackgroundColor: Colors.white12,
                    disabledForegroundColor: Colors.white54,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 2,
                  ),
                  icon: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(color: Color(0xFF0A141E), strokeWidth: 2),
                        )
                      : Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: (isSubmitting || isLoadingPreviews || selectedCities.isEmpty)
                              ? Colors.white54
                              : const Color(0xFF0A141E),
                        ),
                  label: Text(
                    'Fechar Selecionadas (${selectedCities.length})',
                    style: TextStyle(
                      color: (isSubmitting || isLoadingPreviews || selectedCities.isEmpty)
                          ? Colors.white54
                          : const Color(0xFF0A141E),
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _mostrarDialogPendenciasCidade(BuildContext parentDialogCtx, String cityName, List<dynamic> pendingClients) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A2535),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.receipt_long, color: Colors.amberAccent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pendências em $cityName',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: pendingClients.length,
            itemBuilder: (context, index) {
              final c = pendingClients[index] as Map<String, dynamic>;
              return Card(
                color: Colors.white.withOpacity(0.05),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                child: ListTile(
                  title: Text(c['name']?.toString() ?? 'Cliente',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                  subtitle: Text(
                      'Ficha ${c['sequenceNumber'] ?? ''} • ${c['reason'] ?? c['neighborhood'] ?? ''}',
                      style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  trailing: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF4FC3F7),
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      Navigator.pop(parentDialogCtx);
                      final fullClient = _sellerClients.firstWhere(
                        (sc) => sc['id'] == c['id'],
                        orElse: () => c,
                      );
                      _openClientDetail(fullClient);
                    },
                    child: const Text('Resolver', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  Widget _buildStatRow(String label, String value, {bool isBold = false, Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        Text(
          value,
          style: TextStyle(
            color: color ?? Colors.white,
            fontSize: 13,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ],
    );
  }

  void _showNotificacoesVendedorDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1A2535),
              title: const Text('Notificações e Pendências', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              content: FutureBuilder<List<dynamic>>(
                future: ApiService().getNotifications(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      width: 100, height: 100,
                      child: Center(child: CircularProgressIndicator(color: Colors.orangeAccent)),
                    );
                  }
                  if (snapshot.hasError) {
                    return const Text('Erro ao carregar notificações.', style: TextStyle(color: Colors.redAccent));
                  }
                  
                  final notifications = snapshot.data ?? [];
                  if (notifications.isEmpty) {
                    return const Text('Tudo limpo! Nenhuma pendência.', style: TextStyle(color: Colors.white70));
                  }

                  return SizedBox(
                    width: double.maxFinite,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: notifications.length,
                      itemBuilder: (context, index) {
                        final notif = notifications[index];
                        final senderName = notif['sender'] != null ? notif['sender']['name'] : 'Sistema';
                        
                        IconData icon;
                        switch (notif['type']) {
                          case 'COVER_TRANSFER_REQUEST':
                          case 'STOCK_TRANSFER_COVER': icon = Icons.layers_rounded; break;
                          case 'STOCK_TRANSFER_BOOK': icon = Icons.menu_book_rounded; break;
                          case 'COST_APPROVAL': icon = Icons.attach_money_rounded; break;
                          case 'FLEET_URGENT': icon = Icons.warning_amber_rounded; break;
                          case 'KM_REQUEST': icon = Icons.speed_rounded; break;
                          default: icon = Icons.notifications_active_rounded;
                        }

                        return LedCard(
                          color: Colors.white.withOpacity(0.05),
                          child: ListTile(
                            leading: Icon(icon, color: Colors.orangeAccent),
                            title: Text('$senderName \u2794 Você', style: const TextStyle(color: Colors.white, fontSize: 14)),
                            subtitle: Text(notif['message'] ?? 'Notificação', style: const TextStyle(color: Colors.white70)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (notif['type'] == 'KM_REQUEST')
                                  IconButton(
                                    icon: const Icon(Icons.edit, color: Colors.blueAccent),
                                    onPressed: () {
                                      Navigator.pop(context); // Close notifications dialog
                                      KmRequestHelper.checkKmRequests(context);
                                    },
                                  )
                                else ...[
                                  IconButton(
                                    icon: const Icon(Icons.close, color: Colors.redAccent),
                                    onPressed: () async {
                                      try {
                                        await ApiService().actionNotification(notif['id'], 'REJECT');
                                        if (mounted) setDialogState(() {}); // Refreshes FutureBuilder
                                      } catch (e) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro: ${UIHelpers.friendlyError(e)}')));
                                        }
                                      }
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.check, color: Colors.greenAccent),
                                    onPressed: () async {
                                      try {
                                        await ApiService().actionNotification(notif['id'], 'ACCEPT');
                                        if (mounted) setDialogState(() {});
                                      } catch (e) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro: ${UIHelpers.friendlyError(e)}')));
                                        }
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    _fetchUnreadNotifications();
                  },
                  child: const Text('Fechar', style: TextStyle(color: Colors.white70)),
                ),
              ],
            );
          }
        );
      },
    );
  }



  void _openQRScanner() {
    Navigator.push(context, MaterialPageRoute(builder: (context) {
      return Scaffold(
        appBar: AppBar(title: const Text('Ler QR Code', style: TextStyle(color: Colors.white)), backgroundColor: const Color(0xFF0D1B2A), iconTheme: const IconThemeData(color: Colors.white)),
        body: MobileScanner(
          onDetect: (capture) {
            final List<Barcode> barcodes = capture.barcodes;
            if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
              final String code = barcodes.first.rawValue!;
              Navigator.pop(context);
              _codeController.text = code;
              _searchClient();
            }
          },
        ),
      );
    }));
  }

  @override
  Widget build(BuildContext context) {
    final palette = LumoraTheme.of(context, isAdmin: false);
    return Scaffold(
      backgroundColor: palette.scaffoldBg,
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopQuickActionsBar(),
                    const SizedBox(height: 16),
                    _buildClientList(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopQuickActionsBar() {
    final provider = context.watch<CompanyFeaturesProvider>();
    final features = provider.current;
    final regime = provider.regime;
    final buttons = <Widget>[
      if (features.crediario)
        _buildTopActionButton(
          icon: Icons.account_balance_wallet_rounded,
          label: 'Meu\nCrediário',
          accentColor: const Color(0xFF00E5FF),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TelaCarteiraCrediarioVendedor(),
              ),
            );
          },
        ),
      if (features.agendaLembretes)
        _buildTopActionButton(
          icon: Icons.calendar_month_rounded,
          label: 'Abrir\nAgenda',
          accentColor: const Color(0xFF4FC3F7),
          badgeCount: _personalAppointments.length,
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TelaAgenda()),
            ).then((_) => _fetchClients());
          },
        ),
      if (features.estoqueCapas)
        _buildTopActionButton(
          icon: Icons.layers_rounded,
          label: 'Transferir\nCapas',
          accentColor: const Color(0xFFFFB74D),
          onTap: () => showTransferCapasDialog(
            context,
            onTransferred: _fetchClients,
          ),
        ),
      if (features.custosViagem)
        _buildTopActionButton(
          icon: Icons.receipt_long_rounded,
          label: 'Lançar\nDespesa',
          accentColor: const Color(0xFFA855F7),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CostEntryScreen()),
            );
          },
        ),
      _buildTopActionButton(
        icon: Icons.qr_code_scanner_rounded,
        label: 'Buscar\nFicha',
        accentColor: const Color(0xFF29B6F6),
        onTap: _showBuscaFichaModal,
      ),
      if (features.rotasLotes)
        _buildTopActionButton(
          icon: Icons.swap_horiz_rounded,
          label: 'Distribuição\nVendedor',
          accentColor: const Color(0xFFCE93D8),
          onTap: _showDistribuicaoVendedorModal,
        ),
      if (features.valesPendencias)
        _buildTopActionButton(
          icon: Icons.account_balance_rounded,
          label: 'Meus Vales /\nSolicitar',
          accentColor: const Color(0xFF00E5FF),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TelaMeusVales()),
            );
          },
        ),
      if (regime.isMonthly && regime.showMonthlyExtractToStaff)
        _buildTopActionButton(
          icon: Icons.calendar_month_rounded,
          label: 'Meu Extrato\nMensal',
          accentColor: const Color(0xFF10B981),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TelaExtratoMensalVendedor(),
              ),
            );
          },
        ),
      if (features.valesPendencias || regime.isMonthly)
        _buildTopActionButton(
          icon: Icons.picture_as_pdf_rounded,
          label: 'Meus PDFs\n(365 dias)',
          accentColor: const Color(0xFF38BDF8),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TelaArquivoPdfs365d(isAdmin: false),
              ),
            );
          },
        ),
    ];

    final rows = <Widget>[];
    for (int i = 0; i < buttons.length; i += 2) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 8));
      rows.add(
        Row(
          children: [
            Expanded(child: buttons[i]),
            if (i + 1 < buttons.length) ...[
              const SizedBox(width: 8),
              Expanded(child: buttons[i + 1]),
            ],
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...rows,
        if (features.trocaBooks) ...[
          const SizedBox(height: 10),
          _buildFixedBookExchangeButton(),
        ],
      ],
    );
  }

  Widget _buildFixedBookExchangeButton() {
    final palette = LumoraTheme.of(context, isAdmin: false);
    final selectedCount = _selectedClientIds.length;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _showPeerBookExchangeModal,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: palette.isLight
                  ? [const Color(0xFFF3E8FF), const Color(0xFFE9D5FF)]
                  : const [Color(0xFF2B124C), Color(0xFF4C1D95)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: const Color(0xFFA855F7).withOpacity(0.65),
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFA855F7).withOpacity(0.22),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.swap_horizontal_circle_rounded,
                color: Color(0xFFD8B4FE),
                size: 22,
              ),
              const SizedBox(width: 10),
              Text(
                selectedCount > 0
                    ? 'Trocar Book ($selectedCount selecionado${selectedCount > 1 ? 's' : ''})'
                    : 'Trocar Book',
                style: TextStyle(
                  color: palette.isLight ? const Color(0xFF581C87) : Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (selectedCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFA855F7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$selectedCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopActionButton({
    required IconData icon,
    required String label,
    required Color accentColor,
    required VoidCallback onTap,
    int badgeCount = 0,
  }) {
    final palette = LumoraTheme.of(context, isAdmin: false);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette.isLight
              ? [Colors.white, palette.surfaceAlt]
              : const [Color(0xFF13273A), Color(0xFF1A2634)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: palette.isLight
              ? palette.border
              : accentColor.withOpacity(0.45),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: palette.isLight
                ? Colors.black.withOpacity(0.05)
                : accentColor.withOpacity(0.1),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: accentColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        icon,
                        color: palette.isLight ? palette.accentText : accentColor,
                        size: 22,
                      ),
                    ),
                    if (badgeCount > 0)
                      Positioned(
                        right: -4,
                        top: -4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            badgeCount.toString(),
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showBuscaFichaModal() {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1A2535),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: const Color(0xFF4FC3F7).withOpacity(0.35)),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          title: Row(
            children: [
              const Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF4FC3F7), size: 22),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Buscar por código da ficha',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
              IconButton(
                onPressed: () {
                  Navigator.pop(dialogCtx);
                  _openQRScanner();
                },
                icon: const Icon(Icons.camera_alt, color: Color(0xFF4FC3F7)),
                tooltip: 'Ler QR Code',
              ),
              IconButton(
                onPressed: () => Navigator.pop(dialogCtx),
                icon: const Icon(Icons.close, color: Colors.white54, size: 20),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Busque por código permanente, nome da criança ou responsável',
                style: TextStyle(color: Color(0xFF90CAF9), fontSize: 12),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeController,
                      autofocus: true,
                      style: const TextStyle(color: Colors.white),
                      textCapitalization: TextCapitalization.words,
                      onSubmitted: (_) {
                        Navigator.pop(dialogCtx);
                        _searchClient();
                      },
                      decoration: InputDecoration(
                        hintText: 'Código, Criança ou Responsável...',
                        hintStyle: TextStyle(color: Colors.white.withOpacity(0.3)),
                        prefixIcon: const Icon(Icons.tag_rounded, color: Color(0xFF4FC3F7), size: 18),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: Colors.white.withOpacity(0.15)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFF4FC3F7), width: 1.5),
                        ),
                        filled: true,
                        fillColor: Colors.white.withOpacity(0.05),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0288D1), Color(0xFF4FC3F7)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: IconButton(
                      onPressed: () {
                        Navigator.pop(dialogCtx);
                        _searchClient();
                      },
                      icon: const Icon(Icons.search_rounded, color: Colors.white, size: 22),
                      tooltip: 'Buscar ficha',
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showPeerBookExchangeModal() async {
    final eligibleBooks = _sellerClients.where((c) {
      final isCityClosed = c['cityClosedAt'] != null;
      final outcome = (c['outcomeStatus'] ?? 'PENDING').toString().toUpperCase();
      final status = (c['bookStatus'] ?? '').toString().toUpperCase();
      return !isCityClosed &&
          outcome == 'PENDING' &&
          (status == 'DISTRIBUTED' || status == 'DISTRIBUTED_REBOLO');
    }).toList();

    if (eligibleBooks.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Nenhum book pendente disponível na sua rota para troca direta.',
            ),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    final Set<String> chosenBookIds = eligibleBooks
        .map((c) => c['id'].toString())
        .where((id) => _selectedClientIds.contains(id))
        .toSet();
    if (chosenBookIds.isEmpty && eligibleBooks.length == 1) {
      chosenBookIds.add(eligibleBooks.first['id'].toString());
    }

    final partnerLoginCtrl = TextEditingController();
    final partnerPasswordCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final filterBooksCtrl = TextEditingController();

    List<Map<String, dynamic>> availablePartners = [];
    bool loadingPartners = true;
    String? partnerLoadError;
    String? selectedPartnerId;
    bool obscurePassword = true;
    bool submitting = false;
    String? submitError;
    bool partnersFetchStarted = false;

    await showDialog(
      context: context,
      barrierDismissible: !submitting,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            if (!partnersFetchStarted) {
              partnersFetchStarted = true;
              ApiService().getPeerExchangeSellers().then((list) {
                if (!ctx.mounted) return;
                setModalState(() {
                  availablePartners = list;
                  loadingPartners = false;
                  if (availablePartners.isNotEmpty) {
                    selectedPartnerId = availablePartners.first['id']?.toString();
                  }
                });
              }).catchError((e) {
                if (!ctx.mounted) return;
                setModalState(() {
                  loadingPartners = false;
                  partnerLoadError = e.toString().replaceFirst('Exception: ', '');
                });
              });
            }

            final query = filterBooksCtrl.text.trim().toLowerCase();
            final visibleBooks = eligibleBooks.where((b) {
              if (query.isEmpty) return true;
              final name = (b['name'] ?? '').toString().toLowerCase();
              final code = (b['visibleCode'] ?? b['sequenceNumber'] ?? '').toString().toLowerCase();
              final city = (b['city'] ?? '').toString().toLowerCase();
              return name.contains(query) || code.contains(query) || city.contains(query);
            }).toList();

            Map<String, dynamic>? selectedPartnerObj;
            if (selectedPartnerId != null) {
              for (final p in availablePartners) {
                if (p['id']?.toString() == selectedPartnerId) {
                  selectedPartnerObj = p;
                  break;
                }
              }
            }

            return AlertDialog(
              backgroundColor: const Color(0xFF140D24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.55)),
              ),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              title: Row(
                children: [
                  const Icon(
                    Icons.swap_horizontal_circle_rounded,
                    color: Color(0xFFD8B4FE),
                    size: 24,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Troca Direta de Books',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: submitting ? null : () => Navigator.pop(dialogCtx),
                    icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Transfira books diretamente para outro vendedor ativo da empresa sem aguardar aprovação do Admin. O vendedor receptor confirma na hora com login e senha.',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                      if (loadingPartners)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFFA855F7),
                            ),
                          ),
                        )
                      else if (partnerLoadError != null)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            partnerLoadError!,
                            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                          ),
                        )
                      else if (availablePartners.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.orangeAccent.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'Nenhum outro vendedor ativo e desbloqueado encontrado na sua empresa.',
                            style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          value: selectedPartnerId,
                          dropdownColor: const Color(0xFF1E1338),
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Vendedor parceiro ativo',
                            labelStyle: const TextStyle(color: Color(0xFFD8B4FE), fontSize: 12),
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.06),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: Colors.white24),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: Color(0xFFA855F7)),
                            ),
                          ),
                          items: availablePartners
                              .map(
                                (p) => DropdownMenuItem<String>(
                                  value: p['id']?.toString(),
                                  child: Text(
                                    '${p['name'] ?? 'Vendedor'}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: submitting
                              ? null
                              : (val) => setModalState(() {
                                    selectedPartnerId = val;
                                    submitError = null;
                                  }),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Books selecionados (${chosenBookIds.length}/${eligibleBooks.length})',
                              style: const TextStyle(
                                color: Color(0xFFD8B4FE),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: submitting
                                ? null
                                : () => setModalState(() {
                                      if (chosenBookIds.length == visibleBooks.length) {
                                        chosenBookIds.clear();
                                      } else {
                                        for (final b in visibleBooks) {
                                          chosenBookIds.add(b['id'].toString());
                                        }
                                      }
                                    }),
                            child: Text(
                              chosenBookIds.length == visibleBooks.length
                                  ? 'Limpar'
                                  : 'Selecionar visíveis',
                              style: const TextStyle(
                                color: Color(0xFF4FC3F7),
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                      TextField(
                        controller: filterBooksCtrl,
                        onChanged: (_) => setModalState(() {}),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'Filtrar book por código, mãe ou cidade...',
                          hintStyle: TextStyle(color: Colors.white.withOpacity(0.35), fontSize: 12),
                          prefixIcon: const Icon(Icons.search, color: Colors.white54, size: 18),
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.05),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 165),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.03),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white.withOpacity(0.1)),
                        ),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: visibleBooks.length,
                          itemBuilder: (_, idx) {
                            final b = visibleBooks[idx];
                            final id = b['id'].toString();
                            final code = (b['visibleCode'] ?? b['sequenceNumber'] ?? 'S/N').toString();
                            final name = (b['name'] ?? 'Ficha').toString();
                            final city = (b['city'] ?? '').toString();
                            final checked = chosenBookIds.contains(id);
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              activeColor: const Color(0xFFA855F7),
                              checkColor: Colors.white,
                              onChanged: submitting
                                  ? null
                                  : (val) => setModalState(() {
                                        if (val == true) {
                                          chosenBookIds.add(id);
                                        } else {
                                          chosenBookIds.remove(id);
                                        }
                                        submitError = null;
                                      }),
                              title: Text(
                                '$code • $name',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: city.isNotEmpty
                                  ? Text(
                                      city,
                                      style: const TextStyle(color: Colors.white54, fontSize: 11),
                                    )
                                  : null,
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: partnerLoginCtrl,
                        enabled: !submitting,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Login do vendedor parceiro (CPF ou e-mail)',
                          labelStyle: const TextStyle(color: Colors.white70, fontSize: 12),
                          prefixIcon: const Icon(Icons.person_outline, color: Color(0xFFD8B4FE), size: 18),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.05),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: partnerPasswordCtrl,
                        enabled: !submitting,
                        obscureText: obscurePassword,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Senha do vendedor parceiro selecionado',
                          labelStyle: const TextStyle(color: Colors.white70, fontSize: 12),
                          prefixIcon: const Icon(Icons.lock_outline, color: Color(0xFFD8B4FE), size: 18),
                          suffixIcon: IconButton(
                            onPressed: () => setModalState(() => obscurePassword = !obscurePassword),
                            icon: Icon(
                              obscurePassword ? Icons.visibility_off : Icons.visibility,
                              color: Colors.white54,
                              size: 18,
                            ),
                          ),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.05),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: reasonCtrl,
                        enabled: !submitting,
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Observação da troca (opcional)',
                          labelStyle: const TextStyle(color: Colors.white70, fontSize: 12),
                          prefixIcon: const Icon(Icons.notes_rounded, color: Colors.white54, size: 18),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.05),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      if (submitError != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.redAccent.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
                          ),
                          child: Text(
                            submitError!,
                            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Cancelar', style: TextStyle(color: Colors.white60)),
                ),
                LedButton(
                  onPressed: submitting ||
                          availablePartners.isEmpty ||
                          selectedPartnerId == null ||
                          chosenBookIds.isEmpty
                      ? null
                      : () async {
                          final login = partnerLoginCtrl.text.trim();
                          final pwd = partnerPasswordCtrl.text;
                          if (login.isEmpty || pwd.isEmpty) {
                            setModalState(() {
                              submitError =
                                  'Informe o login (CPF/e-mail) e a senha do vendedor parceiro para concluir a troca.';
                            });
                            return;
                          }
                          setModalState(() {
                            submitting = true;
                            submitError = null;
                          });
                          try {
                            final res = await ApiService().executePeerBookExchange(
                              targetSellerId: selectedPartnerId!,
                              partnerLogin: login,
                              partnerPassword: pwd,
                              clientIds: chosenBookIds.toList(),
                              reason: reasonCtrl.text.trim(),
                            );
                            if (mounted) {
                              setState(() {
                                _selectedClientIds.removeAll(chosenBookIds);
                                _sellerClients.removeWhere(
                                  (c) => chosenBookIds.contains(c['id']?.toString()),
                                );
                              });
                            }
                            await _fetchClients();
                            if (dialogCtx.mounted) {
                              Navigator.pop(dialogCtx);
                            }
                            if (mounted) {
                              final partnerName =
                                  selectedPartnerObj?['name']?.toString() ?? 'parceiro';
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    res['message']?.toString() ??
                                        'Troca direta de ${chosenBookIds.length} book(s) concluída com $partnerName!',
                                  ),
                                  backgroundColor: const Color(0xFF2E7D32),
                                ),
                              );
                            }
                          } catch (e) {
                            setModalState(() {
                              submitting = false;
                              submitError = e.toString().replaceFirst('Exception: ', '');
                            });
                          }
                        },
                  style: LedButton.styleFrom(
                    backgroundColor: const Color(0xFF7E22CE),
                    disabledBackgroundColor: Colors.grey.shade800,
                  ),
                  child: submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Confirmar Troca',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showDistribuicaoVendedorModal() {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1A1A2E),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: const Color(0xFFCE93D8).withOpacity(0.5)),
              ),
              titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              title: Row(
                children: [
                  const Icon(Icons.swap_horiz_rounded, color: Color(0xFFCE93D8), size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Distribuição entre Vendedores',
                      style: TextStyle(color: Color(0xFFCE93D8), fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Atribua os books da sua rota para os vendedores da sua equipe.',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<Map<String, dynamic>>(
                    isExpanded: true,
                    value: _selectedSellerForTransfer,
                    hint: const Text(
                      'Selecione o vendedor da empresa',
                      style: TextStyle(color: Colors.white54),
                      overflow: TextOverflow.ellipsis,
                    ),
                    dropdownColor: const Color(0xFF1A1A2E),
                    items: _companySellers.map((seller) {
                      return DropdownMenuItem<Map<String, dynamic>>(
                        value: seller,
                        child: Text(
                          seller['name'] ?? 'Vendedor',
                          style: const TextStyle(color: Colors.white),
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      setState(() {
                        _selectedSellerForTransfer = val;
                      });
                      setDialogState(() {});
                    },
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF1A2535),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.white12),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFCE93D8)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  LedButton.icon(
                    onPressed: _selectedSellerForTransfer == null
                        ? null
                        : () {
                            Navigator.pop(dialogCtx);
                            _showRepassBookDialog();
                          },
                    icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
                    label: const Text('Escanear / Repassar Book', style: TextStyle(color: Colors.white)),
                    style: LedButton.styleFrom(
                      backgroundColor: const Color(0xFF9C27B0),
                      disabledBackgroundColor: Colors.grey.shade800,
                      minimumSize: const Size(double.infinity, 45),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildHeader() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0D1B2A), Color(0xFF0D3B6E)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Linha superior: ícone + saudação + botão de ações
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: [Color(0xFF4FC3F7), Color(0xFF0288D1)]),
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                            color: const Color(0xFF0288D1).withOpacity(0.4),
                            blurRadius: 12,
                            offset: const Offset(0, 4)),
                      ],
                    ),
                    child: const Icon(Icons.sell_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '$_greeting, $_userName',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        const Text('Painel do Vendedor',
                            style: TextStyle(
                                color: Color(0xFF90CAF9), fontSize: 12)),
                      ],
                    ),
                  ),
                  // 2 botões verticais independentes: Notificações (topo) e Configurações (baixo)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Botão Superior: Notificações
                      Semantics(
                        label: 'Notificações',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _showNotificacoesVendedorDialog,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white.withOpacity(0.18)),
                            ),
                            child: _unreadNotifs > 0
                                ? Badge(
                                    label: Text(_unreadNotifs.toString()),
                                    child: const Icon(Icons.notifications_active_rounded, color: Colors.orangeAccent, size: 20),
                                  )
                                : const Icon(Icons.notifications_none_rounded, color: Colors.white70, size: 20),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      // Botão Inferior: Configurações
                      Semantics(
                        label: 'Configurações',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SettingsScreen(
                                  canManageRoi: false,
                                  isFotografo: false,
                                  isVendedor: true,
                                ),
                              ),
                            ).then((_) => _fetchClients());
                          },
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white.withOpacity(0.18)),
                            ),
                            child: const Icon(Icons.settings_outlined, color: Colors.white70, size: 20),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              // Frase motivacional — máx 2 linhas com reticências
              if (_verse.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _verse,
                  style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                      fontStyle: FontStyle.italic),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showRepassBookDialog() {
    if (_selectedSellerForTransfer == null) return;
    final codeCtrl = TextEditingController();
    final sellerName = _selectedSellerForTransfer!['name'] ?? 'Vendedor';
    final sellerId = _selectedSellerForTransfer!['id'] as String;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1A2535),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Repassar Book para $sellerName', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Informe o código da ficha/book que deseja repassar para $sellerName:', style: const TextStyle(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 14),
              TextField(
                controller: codeCtrl,
                style: const TextStyle(color: Colors.white, fontFamily: 'monospace'),
                decoration: InputDecoration(
                  labelText: 'Código da Ficha (Ex: CF-EQP1-0001)',
                  labelStyle: const TextStyle(color: Colors.white70),
                  prefixIcon: const Icon(Icons.qr_code, color: Color(0xFFCE93D8)),
                  filled: true,
                  fillColor: Colors.white.withOpacity(0.05),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar', style: TextStyle(color: Colors.white54)),
            ),
            LedButton(
              onPressed: () async {
                final code = codeCtrl.text.trim();
                if (code.isEmpty) return;
                try {
                  await ApiService().assignSeller(code, sellerId);
                  if (mounted) {
                    Navigator.pop(context);
                    _fetchClients();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Book $code repassado para $sellerName com sucesso!'), backgroundColor: Colors.green),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Erro ao repassar book: ${UIHelpers.friendlyError(e)}'), backgroundColor: Colors.red),
                    );
                  }
                }
              },
              style: LedButton.styleFrom(backgroundColor: const Color(0xFF9C27B0)),
              child: const Text('Confirmar Repasse'),
            ),
          ],
        );
      },
    );
  }

  // ignore: unused_element
  Widget _buildDistribuicaoEquipeCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFCE93D8).withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              const Text('Distribuição entre Vendedores',
                  style: TextStyle(color: Color(0xFFCE93D8), fontSize: 18, fontWeight: FontWeight.bold)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFCE93D8).withOpacity(0.2), borderRadius: BorderRadius.circular(8)),
                child: const Text('GERENTE', style: TextStyle(color: Color(0xFFCE93D8), fontSize: 10, fontWeight: FontWeight.bold)),
              )
            ],
          ),
          const SizedBox(height: 12),
          const Text('Atribua os books da sua rota para os vendedores da sua equipe.', style: TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 16),
          DropdownButtonFormField<Map<String, dynamic>>(
            isExpanded: true,
            value: _selectedSellerForTransfer,
            hint: const Text('Selecione o vendedor da empresa', style: TextStyle(color: Colors.white54), overflow: TextOverflow.ellipsis),
            dropdownColor: const Color(0xFF1A1A2E),
            items: _companySellers.map((seller) {
              return DropdownMenuItem<Map<String, dynamic>>(
                value: seller,
                child: Text(seller['name'] ?? 'Vendedor', style: const TextStyle(color: Colors.white), overflow: TextOverflow.ellipsis),
              );
            }).toList(),
            onChanged: (val) {
              setState(() {
                _selectedSellerForTransfer = val;
              });
            },
            decoration: InputDecoration(
              filled: true,
              fillColor: const Color(0xFF1A2535),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white12)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFCE93D8))),
            ),
          ),
          const SizedBox(height: 16),
          LedButton.icon(
            onPressed: _selectedSellerForTransfer == null ? null : _showRepassBookDialog,
            icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
            label: const Text('Escanear / Repassar Book', style: TextStyle(color: Colors.white)),
            style: LedButton.styleFrom(
              backgroundColor: const Color(0xFF9C27B0), 
              disabledBackgroundColor: Colors.grey.shade800,
              minimumSize: const Size(double.infinity, 45)
            ),
          ),
        ],
      )
    );
  }



  // ignore: unused_element
  Widget _buildSearchCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A2535),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: const Color(0xFF4FC3F7).withOpacity(0.2), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Row(children: [
                  Icon(Icons.qr_code_scanner_rounded,
                      color: Color(0xFF4FC3F7), size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text('Buscar por código da ficha',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14),
                        overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),
              IconButton(
                onPressed: _openQRScanner,
                icon: const Icon(Icons.camera_alt, color: Color(0xFF4FC3F7)),
                tooltip: 'Ler QR Code',
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text('Busque por código permanente, nome da criança ou responsável',
              style:
                  TextStyle(color: Color(0xFF90CAF9), fontSize: 12)),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _codeController,
                  style: const TextStyle(
                      color: Colors.white),
                  textCapitalization: TextCapitalization.words,
                  onSubmitted: (_) => _searchClient(),
                  decoration: InputDecoration(
                    hintText: 'Código, Criança ou Responsável...',
                    hintStyle: TextStyle(
                        color: Colors.white.withOpacity(0.3)),
                    prefixIcon: const Icon(Icons.tag_rounded,
                        color: Color(0xFF4FC3F7), size: 18),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                          color: Colors.white.withOpacity(0.15)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                          color: Color(0xFF4FC3F7), width: 1.5),
                    ),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.05),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0288D1), Color(0xFF4FC3F7)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                        color: const Color(0xFF0288D1).withOpacity(0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 4)),
                  ],
                ),
                child: IconButton(
                  onPressed: _searchClient,
                  icon: const Icon(Icons.search_rounded,
                      color: Colors.white, size: 22),
                  tooltip: 'Buscar ficha',
                ),
              ),
            ],
          ),
          if (_searched && _foundClient == null) ...[
            const SizedBox(height: 12),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEF5350).withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: const Color(0xFFEF5350).withOpacity(0.4)),
              ),
              child: const Row(children: [
                Icon(Icons.error_outline,
                    color: Color(0xFFEF5350), size: 16),
                SizedBox(width: 8),
                Text('Ficha não encontrada.',
                    style: TextStyle(
                        color: Color(0xFFEF5350), fontSize: 13)),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildClientList() {
    final pendingClients = _filteredClients.where((c) {
      final outcome = c['outcomeStatus'] as String?;
      final sales = (c['sales'] as List?) ?? [];
      final hasSales = sales.isNotEmpty;
      final hasNonSales = c['nonSales'] != null && (c['nonSales'] as List).isNotEmpty;

      // Trava de Comprovante: Se a ficha foi vendida, mas ainda falta comprovante, permanece nas Pendentes
      if (outcome == 'SOLD' || hasSales) {
        final hasReceipt = sales.isNotEmpty && sales.every((s) => s['receiptUrl'] != null && s['receiptUrl'].toString().trim().isNotEmpty);
        return !hasReceipt;
      }

      if (outcome == 'PENDING') return true;
      if (outcome == 'NON_SALE') return false;
      return !hasSales && !hasNonSales;
    }).toList();

    final revisitClients = _filteredClients.where((c) {
      final outcome = c['outcomeStatus'] as String?;
      final hasSales = c['sales'] != null && (c['sales'] as List).isNotEmpty;
      final hasNonSales = c['nonSales'] != null && (c['nonSales'] as List).isNotEmpty;
      if (outcome == 'SOLD' || hasSales) return false;
      if (outcome == 'NON_SALE') return true;
      return hasNonSales;
    }).toList();

    final soldClients = _filteredClients.where((c) {
      final outcome = c['outcomeStatus'] as String?;
      final sales = (c['sales'] as List?) ?? [];
      final isSold = outcome == 'SOLD' || sales.isNotEmpty;
      if (!isSold) return false;
      // Para entrar nos resolvidos/vendidos, todos os comprovantes devem estar anexados
      final hasReceipt = sales.isNotEmpty && sales.every((s) => s['receiptUrl'] != null && s['receiptUrl'].toString().trim().isNotEmpty);
      return hasReceipt;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            const Text('Clientes do Dia',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold)),
            GestureDetector(
              onTap: () {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const TelaAgenda())).then((_) => _fetchClients());
              },
              child: Text('${_filteredClients.length} fichas | ${_personalAppointments.length} agenda',
                  style: const TextStyle(
                      color: Color(0xFF00E5FF), fontSize: 14, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _filterController,
          onChanged: _filterClientList,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Filtrar por nome, ficha ou cidade',
            hintStyle: TextStyle(color: Colors.white.withOpacity(0.5)),
            prefixIcon: const Icon(Icons.filter_list_rounded,
                color: Color(0xFF90CAF9)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.white.withOpacity(0.15)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  const BorderSide(color: Color(0xFF4FC3F7), width: 1.5),
            ),
            filled: true,
            fillColor: Colors.white.withOpacity(0.05),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
        ),
        const SizedBox(height: 20),

        // ── 1. GRUPO: FICHAS PENDENTES ──────────────────────────────────────────
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            const Icon(Icons.hourglass_top_rounded, color: Color(0xFF4FC3F7), size: 18),
            Text(
              'Fichas Pendentes (${pendingClients.length})',
              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (pendingClients.isEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white10),
            ),
            child: const Center(
              child: Text('Nenhuma ficha pendente.', style: TextStyle(color: Colors.white54, fontSize: 13)),
            ),
          ),
        ] else ...[
          ...pendingClients.map((client) => _buildClientCard(client, outcome: 'PENDING')),
        ],

        const SizedBox(height: 24),

        // ── 2. SEÇÃO RECOLHÍVEL: ATENDIDAS ─────────────────────────────────────
        InkWell(
          onTap: () => setState(() => _atendidasExpanded = !_atendidasExpanded),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.12)),
            ),
            child: Row(
              children: [
                const Icon(Icons.done_all_rounded, color: Color(0xFF81C784), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Fichas Atendidas (${revisitClients.length + soldClients.length})',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                Icon(
                  _atendidasExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
        ),

        if (_atendidasExpanded) ...[
          const SizedBox(height: 16),
          // Subgrupo Revisitas / Não Vendidas
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              const Icon(Icons.replay_rounded, color: Color(0xFFFFB74D), size: 16),
              Text(
                'Revisitas / Não Vendidas (${revisitClients.length})',
                style: const TextStyle(color: Color(0xFFFFB74D), fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (revisitClients.isEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.02),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white10),
              ),
              child: const Center(
                child: Text('Nenhuma ficha em revisita.', style: TextStyle(color: Colors.white38, fontSize: 12)),
              ),
            ),
          ] else ...[
            ...revisitClients.map((client) => _buildClientCard(client, outcome: 'NON_SALE')),
          ],

          const SizedBox(height: 16),
          // Subgrupo Vendidas
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF00E676), size: 16),
              Text(
                'Vendidas (${soldClients.length})',
                style: const TextStyle(color: Color(0xFF00E676), fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (soldClients.isEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.02),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white10),
              ),
              child: const Center(
                child: Text('Nenhuma ficha vendida ainda.', style: TextStyle(color: Colors.white38, fontSize: 12)),
              ),
            ),
          ] else ...[
            ...soldClients.map((client) => _buildClientCard(client, outcome: 'SOLD')),
          ],
        ],

        if (CompanyFeaturesProvider.instance.current.fechamentoDiario) ...[
          const SizedBox(height: 16),
          if (!_hideHistoryAfterCityClosing) ...[
            _buildFechamentoDoDiaCard(),
            const SizedBox(height: 16),
          ] else ...[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF064E3B).withOpacity(0.35),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF10B981).withOpacity(0.5)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Fechamento de Cidade concluído. As fichas encerradas foram arquivadas.',
                      style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          LedButton.icon(
            onPressed: () {
              _showFechamentoCidadeDialog();
            },
            icon: const Icon(Icons.check_circle_outline, color: Colors.white),
            label: const Text('Fechamento de Cidade', style: TextStyle(color: Colors.white)),
            style: LedButton.styleFrom(
              backgroundColor: const Color(0xFFCE93D8),
              minimumSize: const Size(double.infinity, 45),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFechamentoDoDiaCard() {
    return FutureBuilder<String?>(
      future: UIHelpers.getUserId(),
      builder: (context, userSnap) {
        final sellerId = userSnap.data;
        if (sellerId == null || sellerId.isEmpty) return const SizedBox.shrink();

        return FutureBuilder<Map<String, dynamic>>(
          future: ApiService().getSellerClosing(sellerId),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white12),
                ),
                child: const Center(
                  child: Padding(
                    padding: EdgeInsets.all(8.0),
                    child: CircularProgressIndicator(color: Color(0xFF4FC3F7), strokeWidth: 2),
                  ),
                ),
              );
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return const SizedBox.shrink();
            }

            final data = snapshot.data!;
            final totalSalesVal = (data['totalSalesValue'] is num)
                ? (data['totalSalesValue'] as num).toDouble()
                : (double.tryParse(data['totalSalesValue']?.toString() ?? '0') ?? 0.0);
            final salesCount = data['salesCount'] ?? 0;
            final nonSalesCount = data['nonSalesCount'] ?? 0;
            final cashVal = (data['cashValue'] is num)
                ? (data['cashValue'] as num).toDouble()
                : (double.tryParse(data['cashValue']?.toString() ?? '0') ?? 0.0);
            final pixVal = (data['pixValue'] is num)
                ? (data['pixValue'] as num).toDouble()
                : (double.tryParse(data['pixValue']?.toString() ?? '0') ?? 0.0);
            final creditVal = (data['creditValue'] is num)
                ? (data['creditValue'] as num).toDouble()
                : (double.tryParse(data['creditValue']?.toString() ?? '0') ?? 0.0);
            final debitVal = (data['debitValue'] is num)
                ? (data['debitValue'] as num).toDouble()
                : (double.tryParse(data['debitValue']?.toString() ?? '0') ?? 0.0);

            final comissao = (data['commissionAmount'] ??
                    data['commission'] ??
                    data['calculatedCommission'] ??
                    0)
                .toDouble();
            final percentual = normalizeCommissionPercentage(
                data['commissionRate'], data['commissionPercentage']);

            final direction = data['finalDirection']?.toString() ??
                (cashVal > comissao
                    ? 'SELLER_PAYS_COMPANY'
                    : (comissao > cashVal ? 'COMPANY_PAYS_SELLER' : 'SETTLED'));
            final double repasseLiquido = (data['finalAmount'] != null)
                ? (data['finalAmount'] as num).toDouble()
                : (cashVal - comissao).abs();
            final adminPixKey = data['adminPixKey']?.toString().trim();

            return Container(
              margin: const EdgeInsets.only(top: 8, bottom: 4),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF4FC3F7).withOpacity(0.35)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.analytics_rounded, color: Color(0xFF4FC3F7), size: 20),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Fechamento do Dia',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF4FC3F7).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF4FC3F7).withOpacity(0.3)),
                        ),
                        child: const Text(
                          'Somente Visualização',
                          style: TextStyle(
                            color: Color(0xFF4FC3F7),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Consolidação automática diária às 22:59 • Dados imutáveis',
                    style: TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                  const Divider(color: Colors.white12, height: 20),

                  // Resumo Numérico
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.03),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Fichas Atendidas', style: TextStyle(color: Colors.white54, fontSize: 11)),
                              const SizedBox(height: 4),
                              Text('$salesCount vendidas • $nonSalesCount não vendas',
                                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.03),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Total Vendido', style: TextStyle(color: Colors.white54, fontSize: 11)),
                              const SizedBox(height: 4),
                              Text('R\$ ${totalSalesVal.toStringAsFixed(2)}',
                                  style: const TextStyle(color: Color(0xFF00E676), fontSize: 13, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Desdobramento por Método
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.02),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white10),
                    ),
                    child: Column(
                      children: [
                        _buildStatRow('Dinheiro em mãos:', 'R\$ ${cashVal.toStringAsFixed(2)}'),
                        const SizedBox(height: 4),
                        _buildStatRow('Pix recebido:', 'R\$ ${pixVal.toStringAsFixed(2)}'),
                        const SizedBox(height: 4),
                        _buildStatRow('Cartão (Crédito/Débito):', 'R\$ ${(creditVal + debitVal).toStringAsFixed(2)}'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Demonstrativo de Repasse e Comissão
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.04),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStatRow(
                          'Sua Comissão (${percentual.toInt()}%):',
                          'R\$ ${comissao.toStringAsFixed(2)}',
                          color: const Color(0xFFFFB74D),
                          isBold: true,
                        ),
                        const Divider(color: Colors.white12, height: 16),
                        if (direction == 'SELLER_PAYS_COMPANY' && repasseLiquido > 0) ...[
                          _buildStatRow(
                            'Repasse a Fazer à Empresa:',
                            'R\$ ${repasseLiquido.toStringAsFixed(2)}',
                            color: Colors.redAccent,
                            isBold: true,
                          ),
                          if (adminPixKey != null && adminPixKey.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text('Chave Pix Empresa: $adminPixKey',
                                      style: const TextStyle(color: Colors.white70, fontSize: 11),
                                      overflow: TextOverflow.ellipsis),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy, size: 14, color: Color(0xFF4FC3F7)),
                                  tooltip: 'Copiar Pix',
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(text: adminPixKey));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Chave Pix copiada!')),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ] else if (direction == 'COMPANY_PAYS_SELLER' && repasseLiquido > 0) ...[
                          _buildStatRow(
                            'Saldo a Receber da Empresa:',
                            'R\$ ${repasseLiquido.toStringAsFixed(2)}',
                            color: const Color(0xFF00E676),
                            isBold: true,
                          ),
                        ] else ...[
                          _buildStatRow(
                            'Saldo do Dia:',
                            'Tudo Quitado (R\$ 0,00)',
                            color: const Color(0xFF40C4FF),
                            isBold: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ignore: unused_element
  Widget _buildAppointmentsSummaryCard() {
    final today = DateTime.now();
    final startOfToday = DateTime(today.year, today.month, today.day);

    final sortedApps = List<Map<String, dynamic>>.from(_personalAppointments);
    sortedApps.sort((a, b) {
      if (a['dateTime'] == null) return 1;
      if (b['dateTime'] == null) return -1;
      return DateTime.parse(a['dateTime']).compareTo(DateTime.parse(b['dateTime']));
    });

    // Pega os agendamentos a partir do início do dia atual em diante (sem fallback para o passado)
    final upcomingAppointments = sortedApps.where((app) {
      if (app['dateTime'] == null) return false;
      final dt = DateTime.parse(app['dateTime']).toLocal();
      return !dt.isBefore(startOfToday);
    }).toList();

    final List<Map<String, dynamic>> displayApps = upcomingAppointments.take(3).toList();

    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const TelaAgenda()),
        ).then((_) => _fetchClients());
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.event_note_rounded, color: Colors.white),
                SizedBox(width: 8),
                Expanded(
                  child: Text('Abrir Agenda Completa',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis),
                ),
                SizedBox(width: 8),
                Icon(Icons.arrow_forward_ios, color: Colors.white54, size: 16),
              ],
            ),
            if (displayApps.isEmpty) ...[
              const SizedBox(height: 8),
              const Text('Nenhum agendamento para hoje ou datas futuras.', style: TextStyle(color: Colors.white54, fontSize: 13)),
            ] else ...[
              const SizedBox(height: 12),
              const Text('Próximos Agendamentos:', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ...displayApps.map((app) {
                final dt = DateTime.parse(app['dateTime']).toLocal();
                final dateString = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
                final timeString = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
                final isClientApp = app['type'] == 'CLIENT';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(isClientApp ? Icons.business_center : Icons.access_time, size: 14, color: isClientApp ? const Color(0xFF00E5FF) : Colors.amber),
                      const SizedBox(width: 6),
                      Text('$dateString $timeString', style: TextStyle(color: isClientApp ? const Color(0xFF00E5FF) : Colors.amber, fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          app['title'] ?? app['clientName'] ?? 'Compromisso',
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ]
          ],
        ),
      ),
    );
  }

  Widget _buildAgendaItem(Map<String, dynamic> client) {
    final status = client['bookStatus'] as String?;
    
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: UIHelpers.getLedDecoration(status, isAgenda: true),
      child: ListTile(
        onTap: () => _openClientDetail(client),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: Colors.white.withOpacity(0.1),
          child: Text(client['name'].toString().substring(0, 1).toUpperCase(),
              style: const TextStyle(color: Colors.white)),
        ),
        title: Text(client['name'], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        subtitle: Text('Ficha ${client['visibleCode'] ?? client['sequenceNumber'] ?? ''} - ${client['visitTime'] ?? 'Sem horário'}', 
          style: TextStyle(color: Colors.white.withOpacity(0.7))),
        trailing: const Icon(Icons.chevron_right, color: Colors.white54),
      ),
    );
  }

  Widget _buildClientCard(Map<String, dynamic> client, {String outcome = 'PENDING'}) {
    final initials = client['name'].toString().substring(0, 1).toUpperCase();
    final clientId = client['id'] as String;
    final isSelected = _selectedClientIds.contains(clientId);
    final isCityClosed = client['cityClosedAt'] != null;

    final List sales = (client['sales'] is List) ? (client['sales'] as List) : [];
    final Map<String, dynamic>? firstSale = sales.isNotEmpty ? Map<String, dynamic>.from(sales.first) : null;
    final hasReceipt = firstSale != null && firstSale['receiptUrl'] != null && firstSale['receiptUrl'].toString().trim().isNotEmpty;

    final isSoldWithoutReceipt = sales.isNotEmpty && !hasReceipt;

    // Badges e cores
    Color cardBorderColor = const Color(0xFF4FC3F7);
    Widget badgeWidget;

    if (isCityClosed) {
      cardBorderColor = Colors.grey;
      badgeWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.grey.withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.grey),
        ),
        child: const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(Icons.lock_rounded, size: 12, color: Colors.white70),
            Text('Cidade Fechada', style: TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    } else if (isSoldWithoutReceipt) {
      cardBorderColor = Colors.amberAccent;
      badgeWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.amber.withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.amberAccent),
        ),
        child: const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(Icons.warning_amber_rounded, size: 12, color: Colors.amberAccent),
            Text('Comprovante Pendente', style: TextStyle(color: Colors.amberAccent, fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    } else if (outcome == 'SOLD' || (sales.isNotEmpty && hasReceipt)) {
      cardBorderColor = const Color(0xFF00E676);
      badgeWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF00E676).withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF00E676)),
        ),
        child: const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(Icons.check_circle, size: 12, color: Color(0xFF00E676)),
            Text('Vendida', style: TextStyle(color: Color(0xFF00E676), fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    } else if (outcome == 'NON_SALE') {
      cardBorderColor = const Color(0xFFFF9100);
      badgeWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFFF9100).withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFFF9100)),
        ),
        child: const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(Icons.replay_rounded, size: 12, color: Color(0xFFFF9100)),
            Text('Revisita', style: TextStyle(color: Color(0xFFFF9100), fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    } else {
      cardBorderColor = const Color(0xFF4FC3F7);
      badgeWidget = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF4FC3F7).withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF4FC3F7)),
        ),
        child: const Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(Icons.access_time_rounded, size: 12, color: Color(0xFF4FC3F7)),
            Text('Pendente', style: TextStyle(color: Color(0xFF4FC3F7), fontSize: 10, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    }

    return LedCard(
      color: isSelected ? const Color(0xFFCE93D8) : cardBorderColor,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: isSelected ? const BorderSide(color: Color(0xFFCE93D8), width: 2) : BorderSide.none,
      ),
      child: Column(
        children: [
          ListTile(
            onTap: () {
              if (_selectedClientIds.isNotEmpty) {
                setState(() {
                  if (isSelected) {
                    _selectedClientIds.remove(clientId);
                  } else {
                    _selectedClientIds.add(clientId);
                  }
                });
              } else {
                _openClientDetail(client);
              }
            },
            onLongPress: () {
              setState(() {
                if (isSelected) {
                  _selectedClientIds.remove(clientId);
                } else {
                  _selectedClientIds.add(clientId);
                }
              });
            },
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  value: isSelected,
                  onChanged: (val) {
                    setState(() {
                      if (val == true) {
                        _selectedClientIds.add(clientId);
                      } else {
                        _selectedClientIds.remove(clientId);
                      }
                    });
                  },
                  activeColor: const Color(0xFFCE93D8),
                  checkColor: Colors.black,
                ),
                CircleAvatar(
                  backgroundColor: const Color(0xFF0288D1).withOpacity(0.2),
                  child: Text(initials, style: const TextStyle(color: Color(0xFF4FC3F7))),
                ),
              ],
            ),
            title: Text(
              client['name'] ?? 'Cliente',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        'Ficha ${client['visibleCode'] ?? client['sequenceNumber'] ?? ''} · ${client['city'] ?? ''}',
                        style: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 12),
                      ),
                      badgeWidget,
                    ],
                  ),
                  if (isSoldWithoutReceipt && firstSale != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amberAccent.withOpacity(0.4)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.receipt_long, color: Colors.amberAccent, size: 16),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Venda R\$ ${firstSale['value'] ?? '---'} registrada. Anexe o comprovante para finalizar!',
                              style: const TextStyle(color: Colors.amberAccent, fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => _openClientDetail(client),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.amberAccent,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('Anexar', style: TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else if (outcome == 'SOLD' && firstSale != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Valor: R\$ ${firstSale['value'] ?? '---'}',
                      style: const TextStyle(color: Color(0xFF00E676), fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ],
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, color: Colors.white54),
                  color: const Color(0xFF2A2A3E),
                  onSelected: (val) async {
                    if (val == 'forcar_devolucao') {
                      final confirm = await showDialog<bool>(
                        context: context,
                        builder: (_) => AlertDialog(
                          backgroundColor: const Color(0xFF1A1A2E),
                          title: const Text('Forçar Devolução?', style: TextStyle(color: Colors.white)),
                          content: const Text('Isso devolverá a ficha ao administrador imediatamente. Deseja continuar?', style: TextStyle(color: Colors.white70)),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
                            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Devolver', style: TextStyle(color: Colors.orangeAccent))),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        try {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Devolvendo ficha...')));
                          if (client['bookStatus'] == 'DISTRIBUTED_REBOLO') {
                            await ApiService().forceReturnRebolo(clientId);
                          } else {
                            await ApiService().forceReturn(clientId);
                          }
                          setState(() {
                            _sellerClients.remove(client);
                            _selectedClientIds.remove(clientId);
                            if (_foundClient != null && _foundClient!['id'] == client['id']) {
                              _foundClient = null;
                            }
                          });
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ficha devolvida!'), backgroundColor: Colors.green));
                        } catch (e) {
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro ao devolver: $e'), backgroundColor: Colors.red));
                        }
                      }
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'forcar_devolucao',
                      child: Text('Forçar Devolução', style: TextStyle(color: Colors.orangeAccent)),
                    ),
                  ],
                ),
                const Icon(Icons.chevron_right_rounded, color: Colors.white54),
              ],
            ),
          ),
          if (outcome == 'NON_SALE' && !isCityClosed) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _openClientDetail(client),
                  icon: const Icon(Icons.attach_money_rounded, size: 16, color: Color(0xFF00E676)),
                  label: const Text('Registrar venda agora', style: TextStyle(color: Color(0xFF00E676), fontWeight: FontWeight.bold, fontSize: 12)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF00E676)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
