import 'package:flutter/material.dart';
import 'package:blue_thermal_printer/blue_thermal_printer.dart';
import 'package:provider/provider.dart';
import '../servicos/servico_api.dart';
import 'tela_configuracoes.dart';
import 'visao_frota_admin.dart';
import 'visao_fluxo_caixa_admin.dart';
import 'tela_cadastro_custos.dart';
import 'tela_gerenciamento_funcionarios.dart';
import 'visao_prospectos_ia.dart';
import 'visao_fechamento_admin.dart';
import 'visao_estoque_admin.dart';
import '../utils/pdf_generator.dart';
import 'tela_detalhes_cliente_vendedor.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import '../widgets/led_menu_item.dart';
import 'visao_rotas_chegada.dart';
import 'visao_historico_vendas_admin.dart';
import '../widgets/led_button.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../widgets/led_card.dart';
import '../utils/ui_helpers.dart';
import 'visao_estatisticas_admin.dart';
import 'visao_crediario_admin.dart';
import 'visao_conferencia_admin.dart';
import 'tela_vales_admin.dart';
import '../widgets/admin_ficha_actions.dart';
import 'tela_config_operacional_empresa.dart';
import '../widgets/company_pix_dialog.dart';
import '../utils/lumora_theme.dart';
import 'painel_proprietario_empresas.dart';
import '../modelos/company_features.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';
import 'visao_fichas_solo_admin.dart';
import 'tela_agenda.dart';
import 'tela_fechamento_mensal_admin.dart';
import 'tela_liberacoes_pin_admin.dart';
import 'tela_arquivo_pdfs_365d.dart';

// ── Constantes visuais ────────────────────────────────────────────────────────
const _accentPurple = Color(0xFF9C27B0);
const _chartGreen = Color(0xFF43A047);
final _months = ['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun'];

final _teamData = [
  {
    'team': 'Equipe 1 — SP',
    'code': 'EQP1',
    'color': const Color(0xFFAB47BC),
    'sellers': [
      {
        'name': 'Carlos Lima',
        'sales': 42,
        'avg': 380.0,
        'nonSales': 8,
        'monthlySales': [8, 10, 13, 16, 20, 17],
      },
      {
        'name': 'Fernanda Reis',
        'sales': 37,
        'avg': 410.0,
        'nonSales': 5,
        'monthlySales': [10, 12, 15, 19, 22, 21],
      },
    ],
    'monthlySales': [18, 22, 28, 35, 42, 38],
    'monthlyNonSales': [4, 5, 7, 6, 8, 5],
  },
  {
    'team': 'Equipe 2 — Campinas',
    'code': 'EQP2',
    'color': const Color(0xFF7E57C2),
    'sellers': [
      {
        'name': 'Bruno Alves',
        'sales': 31,
        'avg': 355.0,
        'nonSales': 11,
        'monthlySales': [5, 8, 10, 13, 18, 20],
      },
      {
        'name': 'Marina Souza',
        'sales': 45,
        'avg': 425.0,
        'nonSales': 4,
        'monthlySales': [7, 10, 14, 17, 20, 25],
      },
    ],
    'monthlySales': [12, 18, 24, 30, 38, 45],
    'monthlyNonSales': [6, 8, 9, 7, 5, 4],
  },
  {
    'team': 'Equipe 3 — Ribeirão',
    'code': 'EQP3',
    'color': const Color(0xFF5C6BC0),
    'sellers': [
      {
        'name': 'Patrícia Nunes',
        'sales': 28,
        'avg': 370.0,
        'nonSales': 9,
        'monthlySales': [8, 12, 16, 22, 25, 28],
      },
    ],
    'monthlySales': [8, 12, 16, 22, 25, 28],
    'monthlyNonSales': [5, 7, 8, 6, 10, 9],
  },
];

// ── Mock: Estoque não-vendas ──────────────────────────────────────────────────

class AdminErrorBoundary extends StatefulWidget {
  final Widget child;
  final String tabName;
  final VoidCallback onRetry;

  const AdminErrorBoundary({
    super.key,
    required this.child,
    required this.tabName,
    required this.onRetry,
  });

  @override
  State<AdminErrorBoundary> createState() => _AdminErrorBoundaryState();
}

class _AdminErrorBoundaryState extends State<AdminErrorBoundary> {
  bool _hasError = false;

  @override
  void didUpdateWidget(AdminErrorBoundary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabName != widget.tabName) {
      _hasError = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return Container(
        padding: const EdgeInsets.all(24),
        margin: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFCE93D8).withOpacity(0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.shield_outlined,
                color: Color(0xFFCE93D8), size: 48),
            const SizedBox(height: 16),
            const Text(
              'Aba Protegida',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Esta seção está blindada. Se houver falha de conexão ou dados pendentes, clique no botão para recarregar.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 20),
            LedButton(
              onPressed: () {
                setState(() => _hasError = false);
                widget.onRetry();
              },
              style:
                  LedButton.styleFrom(backgroundColor: const Color(0xFFCE93D8)),
              child: const Text('Atualizar Aba',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    }

    return widget.child;
  }
}

// ── AdminDashboard ────────────────────────────────────────────────────────────
class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key});

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard>
    with TickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _navIndex = 13; // Rotas e Chegada + 4 atalhos é a Home padrão
  String? _crediarioInitialFilter;
  bool _conferenciaTodayOnly = false;
  Map<String, dynamic>? _pendingReturnsSummary;
  // métricas
  int _selectedMonth = 5;
  int _selectedTeam = 0;
  List<Map<String, dynamic>> _allClients = [];
  List<dynamic> _upcomingEvents = [];
  late AnimationController _animController;
  late Animation<double> _fadeAnim;

  String _userName = '';
  String _greeting = 'Olá';
  String _verse = '';
  bool _isSupportMode = false;
  String? _supportCompanyName;
  String? _governanceWarningMessage;

  // Mock Rotas Inteligentes -> Nova Estrutura
  List<Map<String, dynamic>> _rotasManuais = [];
  List<Map<String, dynamic>> _booksNaoAtribuidos = [];
  // ignore: unused_field
  Set<String> _pendingReleaseCities = {};

  final Map<String, List<Map<String, dynamic>>> _booksDistribuidos = {};

  List<Map<String, dynamic>> _realPhotoEvents = [];

  List<Map<String, dynamic>> _rotasRebolo = [];
  List<Map<String, dynamic>> _rebolosNaoAtribuidos = [];
  List<Map<String, dynamic>> _rebolosAwaitingReturn = [];
  List<Map<String, dynamic>> _rebolosInStock = [];
  List<Map<String, dynamic>> _rebolosInRoute = [];
  List<Map<String, dynamic>> _rebolosHistory = [];
  int _selectedReboloTab = 0; // 0 = Disponíveis, 1 = Aguardando Devolução, 2 = Em Rota, 3 = Histórico
  int _reboloValidityDays = 365;
  // ignore: unused_field
  List<Map<String, dynamic>> _pendingReleaseBatches = [];
  List<Map<String, dynamic>> _travelVirginBooks = [];
  List<Map<String, dynamic>> _companySellers = [];
  Map<String, Map<String, dynamic>> _sellerAdvanceAlerts = {};

  final Map<String, List<Map<String, dynamic>>> _rebolosDistribuidos = {};

  Future<void> _loadCompanySellers() async {
    try {
      final results = await Future.wait([
        ApiService().getCompanyUsers(),
        ApiService()
            .getAdvancesByRole('SELLER')
            .catchError((_) => <String, dynamic>{}),
      ]);
      final users = results[0] as List<dynamic>;
      final advRes = results[1] as Map<String, dynamic>;
      final Map<String, Map<String, dynamic>> alertsMap = {};
      final profs = (advRes['professionals'] as List?) ?? [];
      for (final p in profs) {
        if (p is Map && p['userId'] != null) {
          alertsMap[p['userId'].toString()] = Map<String, dynamic>.from(p);
        }
      }
      final sellers = users
          .where((user) =>
              user is Map &&
              user['active'] == true &&
              ['SELLER', 'SELLER_MANAGER', 'VENDEDOR'].contains(user['role']))
          .map((user) => Map<String, dynamic>.from(user as Map))
          .toList();
      if (mounted) {
        setState(() {
          _companySellers = sellers;
          _sellerAdvanceAlerts = alertsMap;
        });
      }
    } catch (e) {
      debugPrint('Erro ao carregar vendedores reais: $e');
    }
  }

  DropdownMenuItem<String> _buildSellerDropdownItemWithAdvanceAlert(
      Map<String, dynamic> seller) {
    final sid = seller['id'].toString();
    final sname = (seller['name'] ?? 'Vendedor').toString();
    final adv = _sellerAdvanceAlerts[sid];
    final hasAlert = adv != null && adv['hasAlert'] == true;
    final openCents =
        int.tryParse((adv?['totalOpenCents'] ?? 0).toString()) ?? 0;

    return DropdownMenuItem<String>(
      value: sid,
      child: Row(
        children: [
          Expanded(
            child: Text(
              sname,
              style: TextStyle(
                color: hasAlert ? const Color(0xFFFCA5A5) : Colors.white,
                fontWeight: hasAlert ? FontWeight.bold : FontWeight.normal,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (hasAlert)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withOpacity(0.25),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFEF4444)),
              ),
              child: Text(
                '⚠️ ${formatCentsBRL(openCents)}',
                style: const TextStyle(
                  color: Color(0xFFFCA5A5),
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _sellerName(String sellerId) => _companySellers
      .firstWhere((seller) => seller['id'] == sellerId,
          orElse: () => {'name': 'Vendedor'})['name']
      .toString();

  int _unreadNotifs = 0;

  Future<void> _loadClients() async {
    try {
      final api = ApiService();

      // Fetch rebolos first
      final rebolos = await api.getRebolos();
      int validityDays = _reboloValidityDays;
      if (rebolos.isNotEmpty && rebolos.first is Map && rebolos.first['reboloValidityDays'] != null) {
        validityDays = int.tryParse(rebolos.first['reboloValidityDays'].toString()) ?? validityDays;
      } else {
        try {
          final settings = await api.getReboloSettings();
          validityDays = int.tryParse(settings['reboloValidityDays'].toString()) ?? validityDays;
        } catch (_) {}
      }

      final Set<String> reboloIds =
          rebolos.map((r) => r['id'].toString()).toSet();

      final clients = await api.getAllClients(activeBookOnly: true);
      if (mounted)
        setState(() {
          _allClients = List<Map<String, dynamic>>.from(clients);
          _reboloValidityDays = validityDays;
        });

      final pendingBatches = await api.getPendingBookBatches();
      final travelVirgins = await api
          .getTravelVirginBooks()
          .catchError((_) => <dynamic>[]);
      final pendingReturns = await api
          .getPendingReturns()
          .catchError((_) => <String, dynamic>{});
      if (mounted)
        setState(() {
          _pendingReleaseBatches =
              List<Map<String, dynamic>>.from(pendingBatches);
          _travelVirginBooks = travelVirgins
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _pendingReturnsSummary = pendingReturns;
        });

      final Map<String, List<Map<String, dynamic>>> cityGroups = {};
      final List<Map<String, dynamic>> unassigned = [];
      final Set<String> unreleased = {};

      // Map photographerId -> List of books
      final Map<String, List<Map<String, dynamic>>> photographerBooks = {};
      final Map<String, List<Map<String, dynamic>>> distributedBooks = {};

      for (var client in clients) {
        if (reboloIds.contains(client['id'].toString())) continue;
        final rawStatus = (client['bookStatus'] ?? '').toString().toUpperCase();
        if (client['cityClosedAt'] != null ||
            rawStatus == 'CREATED' ||
            rawStatus == 'SOLD' ||
            rawStatus == 'REBOLO_SOLD' ||
            rawStatus == 'DISCARDED' ||
            rawStatus == 'AWAITING_RETURN' ||
            rawStatus == 'IN_STOCK_REBOLO' ||
            rawStatus == 'DISTRIBUTED_REBOLO') {
          continue;
        }

        final visibleCode = client['visibleCode']?.toString();
        final uuid = client['uuid']?.toString();
        final seq = (client['sequenceNumber'] ?? 'S/N').toString();
        final isOffline = client['isOfflinePending'] == true;
        final displayCode = (visibleCode != null && visibleCode.isNotEmpty)
            ? visibleCode
            : ((seq != 'S/N' && seq.isNotEmpty)
                ? seq
                : (isOffline && uuid != null && uuid.isNotEmpty
                    ? 'PROV-${uuid.substring(0, uuid.length >= 8 ? 8 : uuid.length).toUpperCase()}'
                    : seq));

        final batchId = client['batchId'] ?? client['batch']?['id'];
        final batchName = client['batch']?['name'] ?? client['batchName'] ?? client['batchId'] ?? 'N/A';
        final assignedSeller = client['assignedSeller']?['name']?.toString();
        final trackingLocationType = assignedSeller != null
            ? 'SELLER'
            : (batchId != null ? 'BATCH' : 'UNASSIGNED');
        final trackingLocationLabel = assignedSeller != null
            ? 'Com vendedor: $assignedSeller'
            : (batchId != null ? 'Em lote: $batchName' : 'Sem lote atribuído');

        final b = {
          'id': client['id'],
          'uuid': uuid,
          'visibleCode': visibleCode,
          'ficha': displayCode,
          'lote': batchName,
          'batchId': batchId,
          'bookStatus': rawStatus,
          'assignedSeller': client['assignedSeller'],
          'assignedSellerName': assignedSeller,
          'trackingLocationType': trackingLocationType,
          'trackingLocationLabel': trackingLocationLabel,
          'qr': (uuid != null && uuid.isNotEmpty) ? uuid : seq,
          'cliente': client['name'] ?? client['clientName'] ?? 'Cliente',
          'city': client['city'],
          'photographerId': client['photographerId'],
          'rawClientData': client,
        };

        if (assignedSeller != null) {
          if (!distributedBooks.containsKey(assignedSeller)) {
            distributedBooks[assignedSeller] = [];
          }
          distributedBooks[assignedSeller]!.add(b);
        } else {
          final pId = client['photographer']?['name'] ??
              (client['photographerId'] != null
                  ? 'Fotógrafo #${client['photographerId'].toString().substring(0, client['photographerId'].toString().length > 8 ? 8 : client['photographerId'].toString().length)}'
                  : 'Sem Fotógrafo');
          if (!photographerBooks.containsKey(pId)) {
            photographerBooks[pId] = [];
          }
          photographerBooks[pId]!.add(b);

          final city = client['city'];
          final isReleased = client['releasedForRouting'] == true;

          if (city == null || city.toString().trim().isEmpty) {
            if (isReleased) {
              unassigned.add(b);
            }
          } else {
            if (!isReleased) {
              unreleased.add(city);
              continue; // do not add to routing yet
            }
            if (!cityGroups.containsKey(city)) {
              cityGroups[city] = [];
            }
            cityGroups[city]!.add(b);
          }
        }
      }

      final List<Map<String, dynamic>> routes = [];
      for (var entry in cityGroups.entries) {
        if (entry.value.length >= 5) {
          routes.add({
            'id': 'r_${entry.key}',
            'title': entry.key,
            'books': entry.value,
          });
        } else {
          unassigned.addAll(entry.value);
        }
      }

      final List<Map<String, dynamic>> realEvents = [];
      int colorIndex = 0;
      final colors = [
        const Color(0xFFAB47BC),
        const Color(0xFF7E57C2),
        const Color(0xFF5C6BC0),
        const Color(0xFF4FC3F7)
      ];

      for (var entry in photographerBooks.entries) {
        final teamColor = colors[colorIndex % colors.length];

        // Group books by batchId for this photographer
        final Map<String, List<Map<String, dynamic>>> batchBooks = {};
        for (var b in entry.value) {
          final bId = (b['batchId'] != null && b['batchId'].toString().isNotEmpty)
              ? b['batchId'].toString()
              : (b['city'] ?? 'Sem Lote').toString();
          if (!batchBooks.containsKey(bId)) {
            batchBooks[bId] = [];
          }
          batchBooks[bId]!.add(b);
        }

        final List<Map<String, dynamic>> events = [];
        for (var ev in batchBooks.entries) {
          final bList = ev.value;
          final firstBook = bList.first;
          final batchName = (firstBook['lote'] ?? 'Lote').toString();
          final cities = bList
              .map((x) => (x['city'] ?? 'Sem Cidade').toString().trim())
              .where((s) => s.isNotEmpty)
              .toSet();
          final cityText = cities.length <= 1
              ? (cities.isEmpty ? 'Sem Cidade' : cities.first)
              : '${cities.first} (+${cities.length - 1} ${cities.length - 1 == 1 ? 'cidade' : 'cidades'})';

          events.add({
            'event': 'Lote $batchName',
            'city': '$cityText · ${cities.length} ${cities.length == 1 ? 'cidade' : 'cidades'}',
            'photos': bList.length,
            'books': bList,
            'batchId': ev.key,
          });
        }

        realEvents.add({
          'team': entry.key,
          'code': entry.key
              .substring(0, entry.key.length > 3 ? 3 : entry.key.length)
              .toUpperCase(),
          'color': teamColor,
          'events': events,
          'allBooks': entry.value,
        });

        colorIndex++;
      }

      final List<Map<String, dynamic>> rebolosAwaitingReturn = [];
      final List<Map<String, dynamic>> rebolosInStock = [];
      final List<Map<String, dynamic>> rebolosInRoute = [];
      final List<Map<String, dynamic>> rebolosHistory = [];
      final List<Map<String, dynamic>> rebolosUnassigned = [];
      final Map<String, List<Map<String, dynamic>>> rebolosCityGroups = {};
      final Map<String, List<Map<String, dynamic>>> rebolosDistributed = {};

      for (var client in rebolos) {
        final raw = Map<String, dynamic>.from(client as Map);
        final bookStatus = raw['bookStatus']?.toString() ?? 'IN_STOCK_REBOLO';
        final rawCity = raw['city'];
        final city = (rawCity != null && rawCity.toString().trim().isNotEmpty)
            ? rawCity.toString().trim()
            : 'Sem Cidade';
        final seq = (raw['sequenceNumber'] ?? 'S/N').toString();
        final clientName = (raw['name'] ?? raw['clientName'] ?? 'Cliente').toString();
        final nonSales = (raw['nonSales'] as List?) ?? [];
        final reason = nonSales.isNotEmpty
            ? (nonSales.last['reason']?.toString() ?? 'Não-venda')
            : (raw['outcomeStatus']?.toString() ?? bookStatus);

        final visibleCode = raw['visibleCode']?.toString();
        final uuid = raw['uuid']?.toString();
        final isOffline = raw['isOfflinePending'] == true;
        final displayCode = (visibleCode != null && visibleCode.isNotEmpty)
            ? visibleCode
            : ((seq != 'S/N' && seq.isNotEmpty)
                ? seq
                : (isOffline && uuid != null && uuid.isNotEmpty
                    ? 'PROV-${uuid.substring(0, uuid.length >= 8 ? 8 : uuid.length).toUpperCase()}'
                    : seq));

        final originMap = raw['reboloOrigin'] is Map
            ? Map<String, dynamic>.from(raw['reboloOrigin'] as Map)
            : <String, dynamic>{};
        final validityMap = raw['reboloValidity'] is Map
            ? Map<String, dynamic>.from(raw['reboloValidity'] as Map)
            : <String, dynamic>{};

        final b = {
          'id': raw['id']?.toString() ?? '',
          'uuid': uuid,
          'visibleCode': visibleCode,
          'client': clientName,
          'cliente': clientName,
          'name': clientName,
          'seq': seq,
          'ficha': displayCode,
          'qr': (uuid != null && uuid.isNotEmpty) ? uuid : seq,
          'sequenceNumber': seq,
          'lote': originMap['batchName'] ?? raw['batch']?['name'] ?? raw['batchId'] ?? 'Rebolo',
          'batchId': raw['batchId'] ?? raw['batch']?['id'],
          'reason': reason,
          'city': city,
          'bookStatus': bookStatus,
          'assignedSeller': raw['assignedSeller'],
          'assignedSellerId': raw['assignedSellerId'],
          'originSellerName': originMap['originSellerName'] ?? originMap['lastSellerName'],
          'photographerName': originMap['photographerName'] ?? raw['photographer']?['name'],
          'photographerId': raw['photographerId'],
          'reboloEnteredAt': raw['reboloEnteredAt'] ?? validityMap['enteredAt'] ?? raw['createdAt'],
          'reboloValidityDays': raw['reboloValidityDays'] ?? validityMap['validityDays'] ?? validityDays,
          'reboloValidity': validityMap,
          'reboloOrigin': originMap,
          'rawClientData': raw,
        };

        if (bookStatus == 'AWAITING_RETURN') {
          rebolosAwaitingReturn.add(b);
        } else if (bookStatus == 'DISTRIBUTED_REBOLO' || (raw['assignedSeller'] != null && bookStatus != 'IN_STOCK_REBOLO' && bookStatus != 'SOLD' && bookStatus != 'REBOLO_SOLD' && bookStatus != 'DISCARDED')) {
          rebolosInRoute.add(b);
          final sellerName = raw['assignedSeller']?['name']?.toString() ?? 'Vendedor';
          if (!rebolosDistributed.containsKey(sellerName)) {
            rebolosDistributed[sellerName] = [];
          }
          rebolosDistributed[sellerName]!.add(b);
        } else if (bookStatus == 'REBOLO_SOLD' || bookStatus == 'SOLD' || bookStatus == 'DISCARDED') {
          rebolosHistory.add(b);
        } else {
          // Disponível em estoque para redistribuição
          rebolosInStock.add(b);
          if (city == 'Sem Cidade') {
            rebolosUnassigned.add(b);
          }
          if (!rebolosCityGroups.containsKey(city)) {
            rebolosCityGroups[city] = [];
          }
          rebolosCityGroups[city]!.add(b);
        }
      }

      final List<Map<String, dynamic>> rRoutes = [];
      for (var entry in rebolosCityGroups.entries) {
        final list = entry.value;
        rRoutes.add({
          'id': 'rr_${entry.key}',
          'city': entry.key,
          'title': '${entry.key} (Revisitas)',
          'total': list.length,
          'fichas': list,
          'books': list,
        });
      }
      rRoutes.sort((a, b) => (b['total'] as int).compareTo(a['total'] as int));

      if (mounted) {
        setState(() {
          _booksNaoAtribuidos = unassigned;
          _rotasManuais = routes;
          _pendingReleaseCities = unreleased;
          _realPhotoEvents = realEvents;

          _booksDistribuidos.clear();
          _booksDistribuidos.addAll(distributedBooks);

          _rebolosDistribuidos.clear();
          _rebolosDistribuidos.addAll(rebolosDistributed);

          _rotasRebolo = rRoutes;
          _rebolosNaoAtribuidos = rebolosUnassigned;
          _rebolosAwaitingReturn = rebolosAwaitingReturn;
          _rebolosInStock = rebolosInStock;
          _rebolosInRoute = rebolosInRoute;
          _rebolosHistory = rebolosHistory;
        });
      }
    } catch (e) {
      debugPrint('Erro ao carregar clientes: $e');
    }
  }

  int _defaultNavIndexFor(CompanyFeatures f) {
    if (f.rotasLotes) return 13;
    return 17; // Minhas Fichas & Vender (Modo Solo / Direto)
  }

  bool _isNavIndexAllowed(int idx, CompanyFeatures f) {
    switch (idx) {
      case 0:
        return f.radarEventosIa || f.prospectosRoi;
      case 1:
        return f.rotasLotes && f.estoqueVirgem;
      case 2:
        return f.rotasLotes && f.rebolo;
      case 3:
        return f.frotaVeiculos;
      case 4:
        return f.saudeEmpresa;
      case 5:
        return f.funcionariosEquipes;
      case 7:
        return f.fechamentoDiario;
      case 8:
        return f.estoqueCapas;
      case 9:
        return f.estatisticasBi;
      case 10:
        return true;
      case 12:
        return f.crediario;
      case 13:
        return f.rotasLotes;
      case 14:
        return f.conferenciaQrVenda;
      case 15:
      case 16:
        return f.valesPendencias;
      case 17:
        return true;
      default:
        return f.rotasLotes;
    }
  }

  @override
  void initState() {
    super.initState();
    final initialFeatures = CompanyFeaturesProvider.instance.current;
    _navIndex = _defaultNavIndexFor(initialFeatures);
    _animController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _animController.forward();
    if (initialFeatures.radarEventosIa) {
      _loadUpcomingEvents();
    }
    _fetchUnreadNotifications();
    if (initialFeatures.funcionariosEquipes) {
      _loadCompanySellers();
    }
    _loadClients();
    _checkAutomaticBackup();
    _loadUserData();
    _checkSupportAndGovernanceStatus();
    ApiService().getCompanyFeatures().catchError((_) => <String, dynamic>{});
  }

  Future<void> _checkSupportAndGovernanceStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final localSupport = prefs.getBool('support_mode_active') == true;
      final localSupportName = prefs.getString('support_mode_company_name');
      final session = await ApiService().getSessionStatus();

      if (!mounted) return;

      final isSupport =
          localSupport || (session?['isTemporarySupportSession'] == true);
      final supportCompany = session?['companyName']?.toString() ??
          session?['companyTradeName']?.toString() ??
          localSupportName;

      String? warningMsg;
      if (session?['commercialStatus'] == 'WARNING') {
        final rawReason = session?['commercialStatusReason']?.toString().trim();
        final govWarn = session?['governanceWarning'];
        if (govWarn is Map &&
            govWarn['message'] != null &&
            govWarn['message'].toString().trim().isNotEmpty) {
          warningMsg = govWarn['message'].toString().trim();
        } else if (rawReason != null && rawReason.isNotEmpty) {
          warningMsg = 'Aviso Comercial da Plataforma: $rawReason';
        } else {
          warningMsg =
              'Aviso Comercial: Há pendência administrativa com a Lumora. Regularize para evitar suspensão.';
        }
      }

      setState(() {
        _isSupportMode = isSupport;
        _supportCompanyName = supportCompany;
        _governanceWarningMessage = warningMsg;
      });
    } catch (_) {}
  }

  Future<void> _voltarAoSuperAdmin() async {
    try {
      await ApiService().endSuperAdminSupportLogin();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    final restoreToken = prefs.getString('support_restore_token');
    final restoreRole = prefs.getString('support_restore_role');
    final restoreUserId = prefs.getString('support_restore_user_id');
    final restoreUserName = prefs.getString('support_restore_user_name');
    final restoreCompanyId = prefs.getString('support_restore_company_id');
    final restoreCompanyName = prefs.getString('support_restore_company_name');
    final restoreOwnerSession = prefs.getString('support_restore_owner_session');

    if (restoreToken != null && restoreToken.isNotEmpty) {
      await prefs.setString('jwt_token', restoreToken);
      ApiService().setToken(restoreToken);
    } else {
      ApiService().clearToken();
    }

    if (restoreRole != null && restoreRole.isNotEmpty) {
      await prefs.setString('user_role', restoreRole);
    } else {
      await prefs.setString('user_role', 'PLATFORM_OWNER');
    }
    if (restoreUserId != null && restoreUserId.isNotEmpty) {
      await prefs.setString('user_id', restoreUserId);
    }
    if (restoreUserName != null && restoreUserName.isNotEmpty) {
      await prefs.setString('user_name', restoreUserName);
    }
    if (restoreCompanyId != null && restoreCompanyId.isNotEmpty) {
      await prefs.setString('company_id', restoreCompanyId);
    } else {
      await prefs.remove('company_id');
    }
    if (restoreCompanyName != null && restoreCompanyName.isNotEmpty) {
      await prefs.setString('company_name', restoreCompanyName);
    } else {
      await prefs.remove('company_name');
    }
    if (restoreOwnerSession != null && restoreOwnerSession.isNotEmpty) {
      await prefs.setString('owner_session', restoreOwnerSession);
    }

    await prefs.remove('support_mode_active');
    await prefs.remove('support_mode_company_name');
    await prefs.remove('support_restore_token');
    await prefs.remove('support_restore_role');
    await prefs.remove('support_restore_user_id');
    await prefs.remove('support_restore_user_name');
    await prefs.remove('support_restore_company_id');
    await prefs.remove('support_restore_company_name');
    await prefs.remove('support_restore_owner_session');

    // Garante que nenhuma flag da empresa suportada permaneça em cache
    await CompanyFeaturesProvider.instance.resetToFull();

    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const PainelProprietarioEmpresas()),
      (route) => false,
    );
  }

  Future<void> _loadUserData() async {
    final name = await UIHelpers.getUserName();
    final quote = await ApiService().getDailyQuote();
    if (mounted) {
      setState(() {
        _userName = name;
        _greeting = UIHelpers.getGreeting();
        _verse = quote.isNotEmpty
            ? quote
            : '"A persistência realiza o impossível." - Provérbio Chinês';
      });
    }
  }

  Future<void> _checkAutomaticBackup() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastBackupStr = prefs.getString('last_auto_backup_date');
      DateTime? lastBackup;
      if (lastBackupStr != null) {
        lastBackup = DateTime.tryParse(lastBackupStr);
      }

      final now = DateTime.now();
      // Se não tem backup ou passou de 30 dias
      if (lastBackup == null || now.difference(lastBackup).inDays >= 30) {
        final jsonString = await ApiService().downloadBackup();

        final directory = await getApplicationDocumentsDirectory();
        final file =
            File('${directory.path}/backup_automatico_selectphoto.json');

        await file.writeAsString(jsonString);
        await prefs.setString('last_auto_backup_date', now.toIso8601String());

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Backup automático de 30 dias salvo no dispositivo.'),
            backgroundColor: Colors.green,
          ));
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Erro no backup automático: $e');
      }
    }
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

  Future<void> _loadUpcomingEvents() async {
    try {
      final api = Provider.of<ApiService>(context, listen: false);
      final events = await api.getUpcomingEvents();
      if (mounted) setState(() => _upcomingEvents = events);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Erro ao carregar alertas de eventos: $e');
      }
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _currentTeam => _teamData[_selectedTeam];
  double get _totalSales => (_currentTeam['sellers'] as List)
      .fold(0.0, (s, v) => s + (v['sales'] as int) * (v['avg'] as double));
  double get _avgTicket {
    final sellers = _currentTeam['sellers'] as List;
    return sellers.fold(0.0, (s, v) => s + (v['avg'] as double)) /
        sellers.length;
  }

  int get _totalSalesCount => (_currentTeam['sellers'] as List)
      .fold(0, (s, v) => s + (v['sales'] as int));

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final isDesktop = constraints.maxWidth > 800;

      final palette = LumoraTheme.of(context, isAdmin: true);
      return Scaffold(
        key: _scaffoldKey,
        drawer: !isDesktop ? Drawer(child: _buildSideMenu()) : null,
        backgroundColor: palette.scaffoldBg,
        body: Row(
          children: [
            if (isDesktop) _buildSideMenu(),
            Expanded(
              child: FadeTransition(
                opacity: _fadeAnim,
                child: Column(
                  children: [
                    if (_isSupportMode)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: const BoxDecoration(
                          color: Color(0xFF160D24),
                          border: Border(
                            bottom: BorderSide(
                                color: Color(0xFFA855F7), width: 1.5),
                          ),
                        ),
                        child: SafeArea(
                          bottom: false,
                          child: Row(
                            children: [
                              const Icon(Icons.admin_panel_settings_rounded,
                                  color: Color(0xFFA855F7), size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'MODO SUPORTE AUDITADO • ${_supportCompanyName ?? 'Empresa'}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFA855F7),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  minimumSize: const Size(0, 30),
                                ),
                                icon: const Icon(Icons.exit_to_app_rounded,
                                    size: 14),
                                label: const Text(
                                  'Voltar ao SuperAdmin',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                ),
                                onPressed: _voltarAoSuperAdmin,
                              ),
                            ],
                          ),
                        ),
                      ),
                    _buildHeader(isDesktop: isDesktop),
                    if (_governanceWarningMessage != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withOpacity(0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: const Color(0xFFF59E0B).withOpacity(0.65)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: Color(0xFFFBBF24), size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _governanceWarningMessage!,
                                style: const TextStyle(
                                  color: Color(0xFFFDE68A),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 28, minHeight: 28),
                              icon: const Icon(Icons.close_rounded,
                                  color: Color(0xFFFBBF24), size: 16),
                              onPressed: () => setState(
                                  () => _governanceWarningMessage = null),
                            ),
                          ],
                        ),
                      ),
                    Expanded(child: _buildBody()),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildSideMenu() {
    final provider = context.watch<CompanyFeaturesProvider>();
    final features = provider.current;
    final regime = provider.regime;
    final showSoloFichas = features.soloMode || !features.rotasLotes;
    final hasOpsSection = showSoloFichas ||
        features.rotasLotes ||
        features.estatisticasBi ||
        features.estoqueCapas ||
        features.radarEventosIa;
    final hasRhSection = features.funcionariosEquipes ||
        features.frotaVeiculos ||
        features.comissoes ||
        features.conferenciaQrVenda ||
        features.rebolo;

    return Container(
      width: 250,
      color: const Color(0xFF1A0030),
      child: Column(
        children: [
          const SizedBox(height: 40),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/images/logo_hiper.jpeg',
              width: 180,
              height: 100,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const Icon(
                  Icons.admin_panel_settings_rounded,
                  color: Color(0xFFCE93D8),
                  size: 48),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Central Fotográfica',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          Text(
            features.soloMode ? 'Modo Vendedor Solo' : 'Admin Web',
            style: const TextStyle(color: Color(0xFFCE93D8), fontSize: 14),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (hasOpsSection)
                  Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      title: const Text('OPERAÇÕES E PRODUTOS',
                          style: TextStyle(
                              color: Color(0xFF90CAF9),
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                      initiallyExpanded: true,
                      iconColor: const Color(0xFF90CAF9),
                      collapsedIconColor: const Color(0xFF90CAF9),
                      children: [
                        if (showSoloFichas)
                          _sideMenuItem(17, Icons.sell_rounded,
                              'Minhas Fichas & Vender'),
                        if (features.rotasLotes)
                          _sideMenuItem(13, Icons.home_rounded,
                              'Início • Rotas e Chegada'),
                        if (features.rotasLotes && features.estoqueVirgem)
                          _sideMenuItem(1, Icons.menu_book_rounded, 'Books'),
                        if (features.rotasLotes && features.rebolo)
                          _sideMenuItem(2, Icons.inventory_2_rounded, 'Rebolo'),
                        if (features.estatisticasBi)
                          _sideMenuItem(9, Icons.bar_chart_rounded, 'Estatísticas'),
                        if (features.estoqueCapas)
                          _sideMenuItem(8, Icons.layers_rounded, 'Capas'),
                        if (features.agendaLembretes && showSoloFichas)
                          ListTile(
                            leading: const Icon(Icons.calendar_month_rounded,
                                color: Color(0xFF38BDF8)),
                            title: const Text('Agenda e Lembretes',
                                style: TextStyle(color: Colors.white)),
                            onTap: () {
                              if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                                Navigator.pop(context);
                              }
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const TelaAgenda(),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Divider(color: Colors.white12, height: 1)),
                Theme(
                  data: Theme.of(context)
                      .copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    title: const Text('FINANCEIRO E SAÚDE',
                        style: TextStyle(
                            color: Color(0xFF90CAF9),
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                    initiallyExpanded: !hasOpsSection || showSoloFichas,
                    iconColor: const Color(0xFF90CAF9),
                    collapsedIconColor: const Color(0xFF90CAF9),
                    children: [
                      if (features.saudeEmpresa)
                        _sideMenuItem(
                            4, Icons.attach_money_rounded, 'Financeiro e Saúde'),
                      _sideMenuItem(10, Icons.point_of_sale_rounded,
                          'Histórico de Vendas'),
                      if (features.conferenciaQrVenda)
                        _sideMenuItem(14, Icons.qr_code_scanner_rounded,
                            'Conferência de Vendas (QR)'),
                      if (features.crediario)
                        _sideMenuItem(
                          12,
                          Icons.credit_score_rounded,
                          features.boletosAsaas
                              ? 'Crediário e Boletos'
                              : 'Crediário e Cobranças',
                        ),
                      if (regime.isMonthly || features.comissoes)
                        ListTile(
                          leading: const Icon(Icons.calendar_month_rounded,
                              color: Color(0xFF10B981)),
                          title: Text(
                            regime.isMonthly
                                ? 'Fechamento Mensal ★'
                                : 'Fechamento Mensal',
                            style: const TextStyle(color: Colors.white),
                          ),
                          onTap: () {
                            if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                              Navigator.pop(context);
                            }
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    const TelaFechamentoMensalAdmin(),
                              ),
                            );
                          },
                        ),
                      if (features.valesPendencias)
                        ListTile(
                          leading: const Icon(Icons.payments_rounded,
                              color: Color(0xFFF59E0B)),
                          title: const Text('Vale Funcionário',
                              style: TextStyle(color: Colors.white)),
                          onTap: () {
                            if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                              Navigator.pop(context);
                            }
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const TelaValesAdmin(
                                    profileRole: 'ALL'),
                              ),
                            );
                          },
                        ),
                      ListTile(
                        leading: const Icon(Icons.vpn_key_rounded,
                            color: Color(0xFFD8B4FE)),
                        title: const Text('Liberações & PINs',
                            style: TextStyle(color: Colors.white)),
                        onTap: () {
                          if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                            Navigator.pop(context);
                          }
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const TelaLiberacoesPinAdmin(),
                            ),
                          );
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.picture_as_pdf_rounded,
                            color: Color(0xFF38BDF8)),
                        title: const Text('Arquivo de PDFs (365d)',
                            style: TextStyle(color: Colors.white)),
                        onTap: () {
                          if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                            Navigator.pop(context);
                          }
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  const TelaArquivoPdfs365d(isAdmin: true),
                            ),
                          );
                        },
                      ),
                      if (features.custosViagem)
                        ListTile(
                          leading: const Icon(Icons.money_off,
                              color: Color(0xFFE57373)),
                          title: const Text('Despesas',
                              style: TextStyle(color: Color(0xFFE57373))),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const CostEntryScreen())),
                        ),
                    ],
                  ),
                ),
                if (hasRhSection) ...[
                  const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Divider(color: Colors.white12, height: 1)),
                  Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      title: const Text('RH E LOGÍSTICA',
                          style: TextStyle(
                              color: Color(0xFF90CAF9),
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                      iconColor: const Color(0xFF90CAF9),
                      collapsedIconColor: const Color(0xFF90CAF9),
                      children: [
                        if (features.funcionariosEquipes)
                          _sideMenuItem(
                              5, Icons.people_alt_rounded, 'Funcionários'),
                        if (features.frotaVeiculos)
                          _sideMenuItem(3, Icons.directions_car_rounded, 'Frota'),
                        if (features.comissoes ||
                            features.conferenciaQrVenda ||
                            features.rebolo)
                          ListTile(
                            leading: const Icon(Icons.tune_rounded,
                                color: Color(0xFFA855F7)),
                            title: const Text('Comissões & QR',
                                style: TextStyle(color: Colors.white)),
                            onTap: () {
                              if (_scaffoldKey.currentState?.isDrawerOpen == true) {
                                Navigator.pop(context);
                              }
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const TelaConfigOperacionalEmpresa(),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  void _showNotificacoesDialog() {
    showDialog(
        context: context,
        builder: (context) {
          return StatefulBuilder(builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1A2535),
              title: const Text('Notificações e Pendências',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
              content: FutureBuilder<List<dynamic>>(
                future: ApiService().getNotifications(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      width: 100,
                      height: 100,
                      child: Center(
                          child: CircularProgressIndicator(
                              color: Colors.orangeAccent)),
                    );
                  }
                  if (snapshot.hasError) {
                    return const Text('Erro ao carregar notificações.',
                        style: TextStyle(color: Colors.redAccent));
                  }

                  final notifications = snapshot.data ?? [];
                  if (notifications.isEmpty) {
                    return const Text('Tudo limpo! Nenhuma pendência.',
                        style: TextStyle(color: Colors.white70));
                  }

                  return SizedBox(
                    width: double.maxFinite,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: notifications.length,
                      itemBuilder: (context, index) {
                        final notif = notifications[index];
                        final senderName = notif['sender'] != null
                            ? notif['sender']['name']
                            : 'Sistema';

                        IconData icon;
                        switch (notif['type']) {
                          case 'COVER_TRANSFER_REQUEST':
                          case 'STOCK_TRANSFER_COVER':
                            icon = Icons.layers_rounded;
                            break;
                          case 'STOCK_TRANSFER_BOOK':
                            icon = Icons.menu_book_rounded;
                            break;
                          case 'COST_APPROVAL':
                            icon = Icons.attach_money_rounded;
                            break;
                          case 'FLEET_URGENT':
                            icon = Icons.warning_amber_rounded;
                            break;
                          default:
                            icon = Icons.notifications_active_rounded;
                        }

                        return LedCard(
                          color: Colors.white.withOpacity(0.05),
                          child: ListTile(
                            leading: Icon(icon, color: Colors.orangeAccent),
                            title: Text('$senderName \u2794 Admin',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 14)),
                            subtitle: Text(notif['message'] ?? 'Notificação',
                                style: const TextStyle(color: Colors.white70)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.close,
                                      color: Colors.redAccent),
                                  onPressed: () async {
                                    try {
                                      await ApiService().actionNotification(
                                          notif['id'], 'REJECT');
                                      setDialogState(
                                          () {}); // Refreshes FutureBuilder
                                    } catch (e) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text('Erro: $e')));
                                    }
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.check,
                                      color: Colors.greenAccent),
                                  onPressed: () async {
                                    try {
                                      await ApiService().actionNotification(
                                          notif['id'], 'ACCEPT');
                                      setDialogState(() {});
                                    } catch (e) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text('Erro: $e')));
                                    }
                                  },
                                ),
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
                  child: const Text('Fechar',
                      style: TextStyle(color: Colors.white70)),
                ),
              ],
            );
          });
        });
  }

  void _printUnidadeBluetooth(Map<String, dynamic> ficha) async {
    final bluetooth = BlueThermalPrinter.instance;
    bool? isConnected = await bluetooth.isConnected;
    if (isConnected != true) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Nenhuma impressora conectada! Vá nas configurações.',
                style: TextStyle(color: Colors.white)),
            backgroundColor: Colors.red));
      return;
    }

    final seq = ficha['ficha'] ?? 'S/N';
    final city = ficha['city'] ?? 'Sem Cidade';
    final eventName = ficha['cliente'] ?? 'Evento Desconhecido';

    bluetooth.printNewLine();
    bluetooth.printCustom("LUMORA - FICHA UNICA", 2, 1);
    bluetooth.printNewLine();
    bluetooth.printCustom("Ficha: $seq", 2, 1);
    bluetooth.printCustom("Evento: $eventName", 1, 1);
    bluetooth.printCustom("Cidade: $city", 1, 1);
    bluetooth.printNewLine();
    bluetooth.printCustom("_________________________________", 0, 1);
    bluetooth.printCustom("Obrigado!", 1, 1);
    bluetooth.printNewLine();
    bluetooth.printNewLine();
    bluetooth.printNewLine();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Imprimindo ticket...',
              style: TextStyle(color: Colors.white)),
          backgroundColor: Colors.green));
    }
  }

  void _showReceiveReturnDialog() {
    final codeCtrl = TextEditingController();
    showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
              backgroundColor: lumoraSurfaceDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: lumoraNeonPurple.withOpacity(0.45)),
              ),
              title: const Text('Receber Devolução Física',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Informe o código ou use a câmera QR Code. O sistema roteará automaticamente para Rebolo, Em Viagem (Book Virgem) ou Descarte.',
                      style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openReturnQrScannerModal();
                    },
                    icon: const Icon(Icons.qr_code_scanner_rounded,
                        color: lumoraNeonPurple),
                    label: const Text('Abrir Scanner QR Code (Câmera)',
                        style: TextStyle(color: Color(0xFFD8B4FE))),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: lumoraNeonPurple.withOpacity(0.6)),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: codeCtrl,
                    style: const TextStyle(color: Colors.white),
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Código / Sequência / UUID da Ficha',
                      labelStyle: TextStyle(color: Colors.white54),
                      enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24)),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar',
                        style: TextStyle(color: Colors.white54))),
                LedButton(
                  onPressed: () async {
                    final code = codeCtrl.text.trim();
                    if (code.isEmpty) return;
                    Navigator.pop(ctx);
                    await _processPhysicalReturnScan(code);
                  },
                  child: const Text('Confirmar Baixa'),
                )
              ],
            ));
  }

  Future<Map<String, dynamic>?> _processPhysicalReturnScan(
    String rawCode, {
    String? condition,
    bool showSnackBar = true,
  }) async {
    try {
      final res =
          await ApiService().receiveReturnedBook(rawCode, condition: condition);
      final msg = (res['message'] ?? 'Devolução física confirmada.').toString();
      final routingLabel = (res['routingLabel'] ?? '').toString();
      final progress = res['batchReturnProgress'] is Map
          ? Map<String, dynamic>.from(res['batchReturnProgress'] as Map)
          : null;
      final progressText = progress != null
          ? ' · Bipados ${progress['scannedCount']} de ${progress['totalExpected']} (faltam ${progress['pendingCount']})'
          : '';

      if (mounted && showSnackBar) {
        final isAlready = res['alreadyProcessed'] == true;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${routingLabel.isNotEmpty ? "[$routingLabel] " : ""}$msg$progressText'),
          backgroundColor:
              isAlready ? const Color(0xFF0284C7) : const Color(0xFF16A34A),
          duration: const Duration(seconds: 4),
        ));
      }
      await _loadClients();
      return res;
    } catch (e) {
      if (mounted && showSnackBar) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erro na bipagem: $e'),
          backgroundColor: Colors.red,
        ));
      }
      rethrow;
    }
  }

  void _openReturnQrScannerModal() {
    bool isProcessing = false;
    String? lastScannedRaw;
    DateTime? lastScannedAt;
    String? feedbackMessage;
    String? feedbackSub;
    bool feedbackSuccess = true;
    final manualCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: lumoraBgDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final totalPending = int.tryParse(
                    (_pendingReturnsSummary?['totalPending'] ??
                            _rebolosAwaitingReturn.length)
                        .toString()) ??
                0;
            final totalScanned = int.tryParse(
                    (_pendingReturnsSummary?['totalScanned'] ?? 0).toString()) ??
                0;
            final totalExpected = int.tryParse(
                    (_pendingReturnsSummary?['totalExpected'] ?? totalPending)
                        .toString()) ??
                totalPending;

            Future<void> handleCode(String raw) async {
              final trimmed = raw.trim();
              if (trimmed.isEmpty || isProcessing) return;
              final now = DateTime.now();
              if (lastScannedRaw == trimmed &&
                  lastScannedAt != null &&
                  now.difference(lastScannedAt!).inSeconds < 3) {
                return;
              }
              lastScannedRaw = trimmed;
              lastScannedAt = now;
              setModalState(() => isProcessing = true);

              try {
                final res = await _processPhysicalReturnScan(
                  trimmed,
                  showSnackBar: false,
                );
                if (!ctx.mounted) return;
                final prog = res?['batchReturnProgress'] is Map
                    ? Map<String, dynamic>.from(res!['batchReturnProgress'] as Map)
                    : null;
                setModalState(() {
                  isProcessing = false;
                  feedbackSuccess = true;
                  feedbackMessage =
                      '${res?['routingLabel'] ?? 'Conferido'}: ${res?['message'] ?? 'Devolução registrada'}';
                  feedbackSub = prog != null
                      ? 'Lote/Vendedor: Bipados ${prog['scannedCount']} de ${prog['totalExpected']} · Faltam ${prog['pendingCount']}'
                      : null;
                });
              } catch (e) {
                if (!ctx.mounted) return;
                setModalState(() {
                  isProcessing = false;
                  feedbackSuccess = false;
                  feedbackMessage = e.toString().replaceFirst('Exception: ', '');
                  feedbackSub = null;
                });
              }
            }

            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.88,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
                    decoration: BoxDecoration(
                      color: lumoraSurfaceDark,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(22)),
                      border: Border(
                          bottom: BorderSide(
                              color: lumoraNeonPurple.withOpacity(0.35))),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.qr_code_scanner_rounded,
                            color: lumoraNeonPurple, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Bipar Devolução Física (QR Base)',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15),
                              ),
                              Text(
                                'Bipados $totalScanned de $totalExpected · Faltam $totalPending',
                                style: const TextStyle(
                                    color: Color(0xFFD8B4FE), fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  if (feedbackMessage != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: (feedbackSuccess
                                ? const Color(0xFF16A34A)
                                : const Color(0xFFDC2626))
                            .withOpacity(0.18),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: feedbackSuccess
                                ? const Color(0xFF22C55E)
                                : const Color(0xFFEF4444)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            feedbackMessage!,
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12.5),
                          ),
                          if (feedbackSub != null) ...[
                            const SizedBox(height: 3),
                            Text(
                              feedbackSub!,
                              style: const TextStyle(
                                  color: Color(0xFFBBF7D0), fontSize: 11.5),
                            ),
                          ],
                        ],
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            MobileScanner(
                              onDetect: (capture) {
                                final barcodes = capture.barcodes;
                                if (barcodes.isNotEmpty) {
                                  final raw = barcodes.first.rawValue;
                                  if (raw != null && raw.isNotEmpty) {
                                    handleCode(raw);
                                  }
                                }
                              },
                            ),
                            if (isProcessing)
                              Container(
                                color: Colors.black54,
                                child: const Center(
                                  child: CircularProgressIndicator(
                                      color: lumoraNeonPurple),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        14, 0, 14, 14 + MediaQuery.of(ctx).viewInsets.bottom),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: manualCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            textCapitalization: TextCapitalization.characters,
                            decoration: InputDecoration(
                              hintText: 'Ou digite o código da ficha...',
                              hintStyle: const TextStyle(
                                  color: Colors.white38, fontSize: 12),
                              filled: true,
                              fillColor: lumoraSurfaceDark,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(
                                    color: lumoraNeonPurple.withOpacity(0.4)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                    color: lumoraNeonPurple, width: 1.5),
                              ),
                            ),
                            onSubmitted: (v) async {
                              await handleCode(v);
                              manualCtrl.clear();
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: isProcessing
                              ? null
                              : () async {
                                  final txt = manualCtrl.text;
                                  await handleCode(txt);
                                  manualCtrl.clear();
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: lumoraNeonPurple,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 13),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: const Text('Bipar'),
                        ),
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

  void _showSearchFichasDialog() {
    final searchCtrl = TextEditingController();
    bool isSearching = false;
    List<dynamic> searchResults = [];
    String? searchError;
    bool searched = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.search, color: Color(0xFFCE93D8)),
              SizedBox(width: 8),
              Text('Buscar Ficha', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: searchCtrl,
                  style: const TextStyle(color: Colors.white),
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    hintText: 'Código, nome da criança ou responsável...',
                    hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                    prefixIcon: const Icon(Icons.search, color: Color(0xFFCE93D8), size: 20),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.arrow_forward, color: Color(0xFFCE93D8)),
                      onPressed: () async {
                        final query = searchCtrl.text.trim();
                        if (query.isEmpty) return;
                        setDialogState(() {
                          isSearching = true;
                          searchError = null;
                          searched = true;
                        });
                        try {
                          final res = await ApiService().searchBooks(query);
                          setDialogState(() {
                            searchResults = res;
                            isSearching = false;
                          });
                        } catch (e) {
                          setDialogState(() {
                            searchError = e.toString();
                            isSearching = false;
                          });
                        }
                      },
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Colors.white24),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCE93D8)),
                    ),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.05),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  onSubmitted: (query) async {
                    if (query.trim().isEmpty) return;
                    setDialogState(() {
                      isSearching = true;
                      searchError = null;
                      searched = true;
                    });
                    try {
                      final res = await ApiService().searchBooks(query.trim());
                      setDialogState(() {
                        searchResults = res;
                        isSearching = false;
                      });
                    } catch (e) {
                      setDialogState(() {
                        searchError = e.toString();
                        isSearching = false;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                if (isSearching)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: CircularProgressIndicator(color: Color(0xFFCE93D8)),
                  )
                else if (searchError != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Erro: $searchError', style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                  )
                else if (searched && searchResults.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Nenhuma ficha encontrada.', style: TextStyle(color: Colors.white54, fontSize: 13)),
                  )
                else if (searchResults.isNotEmpty)
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: searchResults.length,
                      separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 1),
                      itemBuilder: (_, i) {
                        final item = searchResults[i];
                        final code = item['visibleCode'] ?? item['sequenceNumber'] ?? 'S/N';
                        final clientName = item['name'] ?? 'Cliente';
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

                        final clientMap = Map<String, dynamic>.from(item as Map);
                        return ListTile(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => SellerClientDetailScreen(
                                  clientData: clientMap,
                                  isFotografo: true,
                                  isAdmin: true,
                                ),
                              ),
                            );
                          },
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          trailing: AdminUniversalFichaMenu(
                            client: clientMap,
                            onActionDone: () {
                              if (ctx.mounted) Navigator.pop(ctx);
                              _loadClients();
                            },
                          ),
                          title: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFCE93D8).withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFFCE93D8).withOpacity(0.5)),
                                ),
                                child: Text(
                                  code.toString(),
                                  style: const TextStyle(color: Color(0xFFCE93D8), fontWeight: FontWeight.bold, fontFamily: 'monospace', fontSize: 11),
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
              child: const Text('Fechar', style: TextStyle(color: Colors.white70)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sideMenuItem(int index, IconData icon, String label) {
    final selected = _navIndex == index;
    return LedMenuItem(
      icon: icon,
      label: label,
      selected: selected,
      onTap: () {
        setState(() {
          if (index == 12) _crediarioInitialFilter = null;
          if (index == 14) _conferenciaTodayOnly = false;
          _navIndex = index;
        });
        if (_scaffoldKey.currentState?.isDrawerOpen == true) {
          Navigator.pop(context);
        }
      },
    );
  }

  // ── Header ─────────────────────────────────────────────────────────────────
  Widget _buildHeader({bool isDesktop = false}) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A0030), Color(0xFF3A0068), Color(0xFF1A0030)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // Esquerda: Admin badge (topo) + Menu 3 barras (baixo)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _accentPurple.withOpacity(0.3),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: _accentPurple.withOpacity(0.5),
                              width: 1.2),
                          boxShadow: [
                            BoxShadow(
                              color: _accentPurple.withOpacity(0.4),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(Icons.admin_panel_settings_rounded,
                            color: Colors.white, size: 20),
                      ),
                      if (!isDesktop) ...[
                        const SizedBox(height: 2),
                        IconButton(
                          constraints:
                              const BoxConstraints(minWidth: 48, minHeight: 44),
                          padding: EdgeInsets.zero,
                          onPressed: () =>
                              _scaffoldKey.currentState?.openDrawer(),
                          icon: const Icon(Icons.menu,
                              color: Colors.white, size: 24),
                          tooltip: 'Abrir Menu',
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(width: 8),
                  // Centro: Boas vindas com nome ampliado + subtítulo
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 2, horizontal: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$_greeting, $_userName',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Painel Administrativo',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Color(0xFF90CAF9),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _verse,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ),
                  const SizedBox(width: 4),
                  // Direita: Notificação (topo) + Configuração (baixo)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 40),
                        padding: EdgeInsets.zero,
                        onPressed: _showSearchFichasDialog,
                        icon: const Icon(Icons.search,
                            color: Color(0xFFCE93D8), size: 22),
                        tooltip: 'Buscar Ficha (Criança/Responsável/Código)',
                      ),
                      IconButton(
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 40),
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          _showNotificacoesDialog();
                        },
                        icon: _unreadNotifs > 0
                            ? Badge(
                                label: Text(_unreadNotifs.toString()),
                                child: const Icon(
                                    Icons.notifications_active_rounded,
                                    color: Colors.orangeAccent,
                                    size: 22),
                              )
                            : const Icon(Icons.notifications_none_rounded,
                                color: Colors.white70, size: 22),
                        tooltip: 'Notificações',
                      ),
                      IconButton(
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 40),
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) =>
                                  const SettingsScreen(canManageRoi: true)));
                        },
                        icon: const Icon(Icons.settings,
                            color: Color(0xFFCE93D8), size: 22),
                        tooltip: 'Configurações',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final features = context.watch<CompanyFeaturesProvider>().current;
    final effectiveNavIndex = _isNavIndexAllowed(_navIndex, features)
        ? _navIndex
        : _defaultNavIndexFor(features);

    Widget tabWidget;
    switch (effectiveNavIndex) {
      case 0:
        tabWidget = const StateProspectsView();
        break;
      case 1:
        tabWidget = _buildPhotosTab();
        break;
      case 2:
        tabWidget = _buildStockTab();
        break;
      case 3:
        tabWidget = const FleetAdminView();
        break;
      case 4:
        tabWidget = const CashFlowAdminView();
        break;
      case 5:
        tabWidget = const EmployeeManagementScreen();
        break;
      case 7:
        tabWidget = const VisaoFechamentoAdmin();
        break;
      case 8:
        tabWidget = const VisaoEstoqueAdmin();
        break;
      case 9:
        tabWidget = const VisaoEstatisticasAdmin();
        break;
      case 10:
        tabWidget = const VisaoHistoricoVendasAdmin();
        break;
      case 12:
        tabWidget = VisaoCrediarioAdmin(
          initialStatusFilter: _crediarioInitialFilter,
        );
        break;
      case 13:
        tabWidget = VisaoRotasChegada(
          onOpenFechamentos: features.fechamentoDiario
              ? () => setState(() => _navIndex = 7)
              : null,
          onOpenEventosIa: features.radarEventosIa
              ? () => setState(() => _navIndex = 0)
              : null,
          onOpenCobrancasDia: features.crediario
              ? () => setState(() {
                    _crediarioInitialFilter = 'DUE_TODAY';
                    _navIndex = 12;
                  })
              : null,
          onOpenConferenciaDia: features.conferenciaQrVenda
              ? () => setState(() {
                    _conferenciaTodayOnly = true;
                    _navIndex = 14;
                  })
              : null,
          onOpenValesFotografos: features.valesPendencias
              ? () => setState(() => _navIndex = 15)
              : null,
          onOpenValesVendedores: features.valesPendencias
              ? () => setState(() => _navIndex = 16)
              : null,
        );
        break;
      case 14:
        tabWidget = VisaoConferenciaAdmin(
          initialTodayOnly: _conferenciaTodayOnly,
        );
        break;
      case 15:
        tabWidget = const TelaValesAdmin(profileRole: 'PHOTOGRAPHER');
        break;
      case 16:
        tabWidget = const TelaValesAdmin(profileRole: 'SELLER');
        break;
      case 17:
        tabWidget = VisaoFichasSoloAdmin(
          onOpenCrediario: features.crediario
              ? () => setState(() {
                    _crediarioInitialFilter = null;
                    _navIndex = 12;
                  })
              : null,
          onOpenHistoricoVendas: () => setState(() => _navIndex = 10),
          onOpenSaudeFinanceira: features.saudeEmpresa
              ? () => setState(() => _navIndex = 4)
              : null,
        );
        break;
      default:
        tabWidget = VisaoFichasSoloAdmin(
          onOpenCrediario: features.crediario
              ? () => setState(() {
                    _crediarioInitialFilter = null;
                    _navIndex = 12;
                  })
              : null,
          onOpenHistoricoVendas: () => setState(() => _navIndex = 10),
          onOpenSaudeFinanceira: features.saudeEmpresa
              ? () => setState(() => _navIndex = 4)
              : null,
        );
    }

    return AdminErrorBoundary(
      tabName: 'Aba $effectiveNavIndex',
      onRetry: () => setState(() {}),
      child: tabWidget,
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ABA 1 — MÉTRICAS
  // ══════════════════════════════════════════════════════════════════════════
  Widget _buildMetricsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_upcomingEvents.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.redAccent.withOpacity(0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.redAccent),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Colors.redAccent, size: 30),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Atenção: Eventos Favoritos Próximos!',
                            style: TextStyle(
                                color: Colors.redAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 16)),
                        const SizedBox(height: 4),
                        Text(
                            'Você possui ${_upcomingEvents.length} evento(s) que ocorrerão nos próximos 5 dias.',
                            style: const TextStyle(color: Colors.white70)),
                      ],
                    ),
                  ),
                  LedButton(
                    onPressed: () =>
                        setState(() => _navIndex = 0), // Go to IA Events
                    style:
                        LedButton.styleFrom(backgroundColor: Colors.redAccent),
                    child: const Text('Ver',
                        style: TextStyle(color: Colors.white)),
                  )
                ],
              ),
            ),
          _buildTeamSelector(),
          const SizedBox(height: 20),
          _buildSummaryCards(),
          const SizedBox(height: 24),
          _buildChart(),
          const SizedBox(height: 24),
          _buildSellersTable(),
          const SizedBox(height: 24),
          _buildSalesVsNonSales(),
          const SizedBox(height: 20),
          _buildRotasInteligentes(),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildTeamSelector() {
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _teamData.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final t = _teamData[i];
          final selected = _selectedTeam == i;
          final color = t['color'] as Color;
          return GestureDetector(
            onTap: () => setState(() => _selectedTeam = i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                gradient: selected
                    ? LinearGradient(colors: [color.withOpacity(0.8), color])
                    : null,
                color: selected ? null : const Color(0xFF1A1A2E),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                    color: selected ? color : Colors.white.withOpacity(0.1)),
                boxShadow: selected
                    ? [
                        BoxShadow(
                            color: color.withOpacity(0.4),
                            blurRadius: 10,
                            offset: const Offset(0, 4))
                      ]
                    : null,
              ),
              child: Text(
                t['code'] as String,
                style: TextStyle(
                  color: selected ? Colors.white : const Color(0xFF90CAF9),
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSummaryCards() {
    final color = _currentTeam['color'] as Color;
    return Row(children: [
      Expanded(
          child: _miniCard(
              'Total Vendas',
              'R\$ ${_totalSales.toStringAsFixed(0)}',
              Icons.attach_money_rounded,
              color)),
      const SizedBox(width: 10),
      Expanded(
          child: _miniCard(
              'Ticket Médio',
              'R\$ ${_avgTicket.toStringAsFixed(0)}',
              Icons.receipt_long_rounded,
              const Color(0xFF7E57C2))),
      const SizedBox(width: 10),
      Expanded(
          child: _miniCard('Qtd. Vendas', '$_totalSalesCount',
              Icons.trending_up_rounded, const Color(0xFF66BB6A))),
    ]);
  }

  Widget _miniCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(
                  color: color, fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 10)),
        ],
      ),
    );
  }

  Widget _buildChart() {
    final team = _currentTeam;
    final sales = team['monthlySales'] as List<int>;
    final nonSales = team['monthlyNonSales'] as List<int>;
    const color = _chartGreen;
    final maxVal = sales.reduce((a, b) => a > b ? a : b).toDouble();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vendas por Mês — ${team['team']}',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13)),
                  const SizedBox(height: 4),
                  Row(children: [
                    _legendDot(color, 'Vendas'),
                    const SizedBox(width: 12),
                    _legendDot(const Color(0xFFEF5350), 'Não-Vendas'),
                  ]),
                ],
              ),
              DropdownButton<int>(
                value: _selectedMonth,
                dropdownColor: const Color(0xFF1A1A2E),
                style: const TextStyle(color: Color(0xFFCE93D8), fontSize: 12),
                underline: const SizedBox(),
                items: List.generate(_months.length,
                    (i) => DropdownMenuItem(value: i, child: Text(_months[i]))),
                onChanged: (v) => setState(() => _selectedMonth = v ?? 5),
              ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 200,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(_months.length, (i) {
                final isSelected = i == _selectedMonth;
                final barHeight = maxVal > 0 ? (sales[i] / maxVal) * 120 : 0.0;
                final nsHeight =
                    maxVal > 0 ? (nonSales[i] / maxVal) * 120 : 0.0;
                return GestureDetector(
                  onTap: () => setState(() => _selectedMonth = i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (isSelected)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text('${sales[i]}',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold)),
                        ),
                      const SizedBox(height: 4),
                      Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 400),
                            curve: Curves.easeOut,
                            width: 26,
                            height: barHeight + nsHeight,
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF5350).withOpacity(0.5),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 400),
                            curve: Curves.easeOut,
                            width: 26,
                            height: barHeight,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: isSelected
                                    ? [color, color.withOpacity(0.7)]
                                    : [
                                        color.withOpacity(0.5),
                                        color.withOpacity(0.3)
                                      ],
                              ),
                              borderRadius: BorderRadius.circular(6),
                              boxShadow: isSelected
                                  ? [
                                      BoxShadow(
                                          color: color.withOpacity(0.5),
                                          blurRadius: 8)
                                    ]
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(_months[i],
                          style: TextStyle(
                              color:
                                  isSelected ? color : const Color(0xFF546E7A),
                              fontSize: 10,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal)),
                    ],
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(children: [
      Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 4),
      Text(label,
          style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 11)),
    ]);
  }

  Widget _buildSellersTable() {
    final sellers = _currentTeam['sellers'] as List;
    final color = _currentTeam['color'] as Color;
    final monthLabel = _months[_selectedMonth];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Desempenho por Vendedor — ${_currentTeam['team']}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13)),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _chartGreen.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _chartGreen.withOpacity(0.4)),
                ),
                child: Text(monthLabel,
                    style: const TextStyle(
                        color: _chartGreen,
                        fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Table(
            columnWidths: const {
              0: FlexColumnWidth(2.2),
              1: FlexColumnWidth(1.0),
              2: FlexColumnWidth(1.4),
              3: FlexColumnWidth(1.6),
              4: FlexColumnWidth(1.0),
            },
            children: [
              TableRow(
                decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(color: Colors.white.withOpacity(0.1))),
                ),
                children: [
                  _tableHeader('Vendedor'),
                  _tableHeader('Vendas'),
                  _tableHeader('Ticket Médio'),
                  _tableHeader('Total Mês'),
                  _tableHeader('Recusas'),
                ],
              ),
              ...sellers.map((s) {
                final monthSales =
                    (s['monthlySales'] as List<int>)[_selectedMonth];
                final avg = s['avg'] as double;
                final totalMes = monthSales * avg;
                return TableRow(children: [
                  _tableCell(s['name'], isName: true),
                  _tableCell('$monthSales', color: const Color(0xFF66BB6A)),
                  _tableCell('R\$ ${avg.toStringAsFixed(0)}', color: color),
                  _tableCell('R\$ ${totalMes.toStringAsFixed(0)}',
                      color: _chartGreen),
                  _tableCell('${s['nonSales']}',
                      color: const Color(0xFFEF5350)),
                ]);
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tableHeader(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text,
          style: const TextStyle(
              color: Color(0xFF90CAF9),
              fontSize: 11,
              fontWeight: FontWeight.bold)),
    );
  }

  Widget _tableCell(String text, {Color? color, bool isName = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(text,
          style: TextStyle(
              color: color ?? Colors.white,
              fontSize: isName ? 12 : 13,
              fontWeight: isName ? FontWeight.normal : FontWeight.bold)),
    );
  }

  Widget _buildSalesVsNonSales() {
    final month = _months[_selectedMonth];
    final sales = (_currentTeam['monthlySales'] as List<int>)[_selectedMonth];
    final nonSales =
        (_currentTeam['monthlyNonSales'] as List<int>)[_selectedMonth];
    final total = sales + nonSales;
    final color = _currentTeam['color'] as Color;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vendas × Não-Vendas — $month',
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13)),
          const SizedBox(height: 6),
          Text('Equipe: ${_currentTeam['team']}',
              style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 11)),
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Row(children: [
              Flexible(
                flex: sales,
                child: Container(height: 14, color: color),
              ),
              Flexible(
                flex: nonSales == 0 ? 1 : nonSales,
                child: Container(
                    height: 14,
                    color: const Color(0xFFEF5350).withOpacity(0.7)),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: _numberStat('Vendas', '$sales', color)),
              Expanded(
                  child: _numberStat(
                      'Não-Vendas', '$nonSales', const Color(0xFFEF5350))),
              Expanded(
                  child: _numberStat(
                      'Total Atend.', '$total', const Color(0xFF90CAF9))),
              Expanded(
                  child: _numberStat(
                      'Conv. %',
                      total > 0
                          ? '${(sales / total * 100).toStringAsFixed(0)}%'
                          : '0%',
                      const Color(0xFF66BB6A))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _numberStat(String label, String value, Color color) {
    return Column(children: [
      Text(value,
          style: TextStyle(
              color: color, fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 2),
      Text(label,
          style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 11),
          textAlign: TextAlign.center),
    ]);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ABA 2 — books POR EQUIPE
  // ══════════════════════════════════════════════════════════════════════════

  int get _totalBooksProduced => _allClients.length;
  int get _booksAguardando =>
      _allClients.where((c) => c['releasedForRouting'] != true).length;
  int get _booksLiberados =>
      _allClients.where((c) => c['releasedForRouting'] == true).length;

  Widget _buildResumoGeralProducao() {
    return Container(
        margin: const EdgeInsets.only(bottom: 20),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Resumo de Produção (Geral)',
                style: TextStyle(
                    color: Color(0xFFCE93D8),
                    fontSize: 18,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _infoBoxProducao('Total Produzido', '$_totalBooksProduced',
                    Colors.blueAccent),
                _infoBoxProducao('Aguardando Rota', '$_booksAguardando',
                    Colors.orangeAccent),
                _infoBoxProducao(
                    'Liberado p/ Rota', '$_booksLiberados', Colors.greenAccent),
              ],
            )
          ],
        ));
  }

  Widget _infoBoxProducao(String label, String value, Color color) {
    return Column(
      children: [
        Text(value,
            style: TextStyle(
                color: color, fontSize: 28, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ],
    );
  }

  Widget _buildListaTodosBooks() {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Todos os Books Produzidos',
              style: TextStyle(
                  color: Color(0xFFCE93D8),
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          if (_allClients.isEmpty)
            const Text('Nenhum book foi produzido ainda.',
                style: TextStyle(color: Colors.white54)),
          ..._allClients.map((c) {
            final name = c['name'] ?? 'Sem Nome';
            final city = c['city'] ?? 'Sem Cidade';
            final seq = c['sequenceNumber'] ?? 'S/N';
            final isReleased = c['releasedForRouting'] == true;

            return LedCard(
              color: Colors.white.withOpacity(0.05),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SellerClientDetailScreen(
                        clientData: c,
                        isFotografo: true,
                      ),
                    ),
                  );
                },
                leading: const CircleAvatar(
                  backgroundColor: Colors.white12,
                  child: Icon(Icons.menu_book, color: Colors.white),
                ),
                title: Text(name,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: Text('Ficha: $seq | Cidade: $city',
                    style: const TextStyle(color: Colors.white70)),
                trailing: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: isReleased
                        ? Colors.green.withOpacity(0.2)
                        : Colors.orange.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    isReleased ? 'Liberado' : 'Aguardando',
                    style: TextStyle(
                      color:
                          isReleased ? Colors.greenAccent : Colors.orangeAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildFechamentoFotografosLive() {
    // Agrupa todos os clientes por fotografo
    final Map<String, String> photographerNames = {};
    final Map<String, int> liveCounts = {};
    final Map<String, int> closedCounts = {};

    for (var c in _allClients) {
      if (c['photographerId'] == null) continue;
      final pid = c['photographerId'];
      final name = c['photographer'] != null
          ? (c['photographer']['name'] ?? 'Sem Nome')
          : 'Sem Nome';
      final status = c['bookStatus'];

      photographerNames[pid] = name;

      if (status == 'CREATED') {
        liveCounts[pid] = (liveCounts[pid] ?? 0) + 1;
      } else if (status == 'AWAITING_RELEASE') {
        closedCounts[pid] = (closedCounts[pid] ?? 0) + 1;
      }
    }

    final pids = photographerNames.keys.toList();

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A2E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Produção ao Vivo (Fotógrafos)',
              style: TextStyle(
                  color: Color(0xFFCE93D8),
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          if (pids.isEmpty)
            const Text('Nenhuma produção recente registrada.',
                style: TextStyle(color: Colors.white54)),
          ...pids.map((pid) {
            final name = photographerNames[pid]!;
            final live = liveCounts[pid] ?? 0;
            final closed = closedCounts[pid] ?? 0;

            if (live == 0 && closed == 0) return const SizedBox.shrink();

            return LedCard(
              color: Colors.white.withOpacity(0.05),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Colors.white12,
                  child: Icon(Icons.camera_alt_outlined, color: Colors.white),
                ),
                title: Text(name,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (live > 0)
                      Text('$live fichas',
                          style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontWeight: FontWeight.bold)),
                    if (closed > 0)
                      Text('Total: $closed fichas (Finalizado)',
                          style: const TextStyle(
                              color: Colors.greenAccent,
                              fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  void _showBooksModal(String title, List<Map<String, dynamic>> books) {
    Set<String> selectedIds = {};
    String? selectedSellerId;
    List<dynamic> sellersList = [];
    bool isLoadingSellers = true;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            if (isLoadingSellers) {
              ApiService().getSellers().then((s) {
                if (ctx.mounted) {
                  setModalState(() {
                    sellersList = s;
                    isLoadingSellers = false;
                  });
                }
              });
            }

            return DraggableScrollableSheet(
              initialChildSize: 0.85,
              minChildSize: 0.4,
              maxChildSize: 0.95,
              expand: false,
              builder: (_, scrollController) {
                final allSelected =
                    books.isNotEmpty && selectedIds.length == books.length;

                return Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white30,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        children: [
                          const Icon(Icons.menu_book_rounded,
                              color: Color(0xFFCE93D8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '$title (${books.length})',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (books.isNotEmpty)
                            TextButton.icon(
                              onPressed: () {
                                setModalState(() {
                                  if (allSelected) {
                                    selectedIds.clear();
                                  } else {
                                    selectedIds = books
                                        .map((b) => b['id'].toString())
                                        .toSet();
                                  }
                                });
                              },
                              icon: Icon(
                                  allSelected
                                      ? Icons.deselect
                                      : Icons.select_all,
                                  color: const Color(0xFFCE93D8),
                                  size: 18),
                              label: Text(
                                  allSelected ? 'Desmarcar' : 'Marcar Tudo',
                                  style: const TextStyle(
                                      color: Color(0xFFCE93D8), fontSize: 12)),
                            ),
                          IconButton(
                            icon:
                                const Icon(Icons.close, color: Colors.white70),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white12, height: 1),
                    Expanded(
                      child: books.isEmpty
                          ? const Center(
                              child: Text(
                                'Nenhum book encontrado nesta seleção.',
                                style: TextStyle(color: Colors.white54),
                              ),
                            )
                          : ListView.builder(
                              controller: scrollController,
                              itemCount: books.length,
                              itemBuilder: (context, index) {
                                final b = books[index];
                                final bId = b['id'].toString();
                                final isSelected = selectedIds.contains(bId);

                                return Container(
                                  color: isSelected
                                      ? const Color(0xFFCE93D8).withOpacity(0.1)
                                      : null,
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        value: isSelected,
                                        activeColor: const Color(0xFFCE93D8),
                                        onChanged: (val) {
                                          setModalState(() {
                                            if (val == true) {
                                              selectedIds.add(bId);
                                            } else {
                                              selectedIds.remove(bId);
                                            }
                                          });
                                        },
                                      ),
                                      Expanded(
                                          child:
                                              _buildBookTile(b, null, false)),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    if (selectedIds.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A1A4A),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withOpacity(0.4),
                                blurRadius: 10,
                                offset: const Offset(0, -2))
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: selectedSellerId,
                                    dropdownColor: const Color(0xFF1A1A2E),
                                    style: const TextStyle(color: Colors.white),
                                    decoration: InputDecoration(
                                      labelText:
                                          'Selecione o Vendedor Destinatário',
                                      labelStyle: const TextStyle(
                                          color: Colors.white70),
                                      filled: true,
                                      fillColor: Colors.white10,
                                      border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide: BorderSide.none),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 8),
                                    ),
                                    items: sellersList
                                        .map<DropdownMenuItem<String>>((s) {
                                      return _buildSellerDropdownItemWithAdvanceAlert(
                                          Map<String, dynamic>.from(s as Map));
                                    }).toList(),
                                    onChanged: (val) {
                                      setModalState(
                                          () => selectedSellerId = val);
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: LedButton.icon(
                                onPressed: selectedSellerId == null
                                    ? null
                                    : () async {
                                        try {
                                          await ApiService().batchAssignClients(
                                              selectedIds.toList(),
                                              selectedSellerId!);
                                          Navigator.pop(ctx);
                                          _loadClients();
                                          if (mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                  content: Text(
                                                      'Sucesso! ${selectedIds.length} fichas distribuídas.'),
                                                  backgroundColor:
                                                      Colors.green),
                                            );
                                          }
                                        } catch (e) {
                                          if (mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                  content: Text(
                                                      'Erro ao atribuir: $e'),
                                                  backgroundColor: Colors.red),
                                            );
                                          }
                                        }
                                      },
                                icon: const Icon(Icons.send_rounded,
                                    color: Colors.white, size: 18),
                                label: Text(
                                    'Distribuir Lote (${selectedIds.length} Fichas)',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold)),
                                style: LedButton.styleFrom(
                                    backgroundColor: Colors.green),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildPhotosTab() {
    int totalEmLote = 0;
    for (final team in _realPhotoEvents) {
      for (final e in team['events'] as List) {
        totalEmLote += e['photos'] as int;
      }
    }
    int totalComVendedor = 0;
    for (final list in _booksDistribuidos.values) {
      totalComVendedor += list.length;
    }
    final int totalGeral = totalEmLote + totalComVendedor;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [

          // Resumo geral
          InkWell(
            onTap: () {
              final allBooksList = <Map<String, dynamic>>[];
              for (final team in _realPhotoEvents) {
                final teamBooks = team['allBooks'] as List?;
                if (teamBooks != null) {
                  allBooksList.addAll(teamBooks.cast<Map<String, dynamic>>());
                }
              }
              for (final sellerBooks in _booksDistribuidos.values) {
                allBooksList.addAll(sellerBooks);
              }
              _showBooksModal('Rastreamento Ativo de Books', allBooksList);
            },
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [lumoraBgDark, lumoraSurfaceDark],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: lumoraNeonPurple.withOpacity(0.45)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: lumoraNeonPurple.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.photo_library_rounded,
                        color: Color(0xFFD8B4FE), size: 26),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Rastreamento Ativo de Books',
                            style: TextStyle(
                                color: Color(0xFFD8B4FE), fontSize: 12)),
                        Text('$totalGeral books ativos',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.bold)),
                        Text(
                            'Em Lotes: $totalEmLote · Com Vendedores: $totalComVendedor (Toque p/ abrir)',
                            style: const TextStyle(
                                color: lumoraNeonPurple, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF160D24),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _travelVirginBooks.isNotEmpty
                    ? const Color(0xFF00E5FF).withOpacity(0.5)
                    : lumoraNeonPurple.withOpacity(0.25),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00E5FF).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.flight_takeoff_rounded,
                          color: Color(0xFF00E5FF), size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Em Viagem — Books Virgens',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _travelVirginBooks.isEmpty
                                ? 'Nenhuma ficha aguardando novo lote no momento.'
                                : '${_travelVirginBooks.length} ficha(s) aguardando novo lote operacional (não vão para o Rebolo).',
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_travelVirginBooks.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ..._travelVirginBooks.map((tv) {
                    final tvCode =
                        (tv['visibleCode'] ?? tv['sequenceNumber'] ?? 'S/N')
                            .toString();
                    final tvName = (tv['name'] ?? 'Cliente').toString();
                    final tvCity = (tv['city'] ?? 'Sem cidade').toString();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: lumoraBgDark.withOpacity(0.65),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: lumoraNeonPurple.withOpacity(0.28)),
                      ),
                      child: ListTile(
                        dense: true,
                        title: Text(
                          '$tvCode · $tvName',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          'Book Virgem (Em Viagem) · $tvCity',
                          style: const TextStyle(
                              color: Color(0xFFD8B4FE), fontSize: 11),
                        ),
                        trailing: AdminUniversalFichaMenu(
                          client: tv,
                          onActionDone: _loadClients,
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 8),
                  ElevatedButton.icon(
                    onPressed: _showCreateTravelBatchDialog,
                    icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                    label: Text(
                      'Gerar Novo Lote (${_travelVirginBooks.length} Book Virgem)',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: lumoraNeonPurple,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Cards por equipe
          ..._realPhotoEvents.map((team) {
            final color = team['color'] as Color;
            final events = team['events'] as List;
            final teamTotal =
                events.fold<int>(0, (s, e) => s + (e['photos'] as int));

            return Container(
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A2E),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withOpacity(0.25)),
              ),
              child: Column(
                children: [
                  // Header da equipe
                  InkWell(
                    onTap: () {
                      final books = List<Map<String, dynamic>>.from(
                          team['allBooks'] ?? []);
                      _showBooksModal('Books - ${team['team']}', books);
                    },
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(20)),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [color.withOpacity(0.15), Colors.transparent],
                        ),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(20)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: color.withOpacity(0.5)),
                            ),
                            child: Text(team['code'] as String,
                                style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(team['team'] as String,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14)),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('$teamTotal',
                                  style: TextStyle(
                                      color: color,
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold)),
                              const Text('books (Toque p/ abrir)',
                                  style: TextStyle(
                                      color: Color(0xFF90CAF9), fontSize: 10)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Eventos
                  ...events.asMap().entries.map((entry) {
                    final i = entry.key;
                    final e = entry.value as Map;
                    final isLast = i == events.length - 1;
                    final eventBooks =
                        List<Map<String, dynamic>>.from(e['books'] ?? []);

                    return InkWell(
                      onTap: () =>
                          _showBooksModal(e['event'] as String, eventBooks),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          border: isLast
                              ? null
                              : Border(
                                  bottom: BorderSide(
                                      color: Colors.white.withOpacity(0.06))),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: color.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(Icons.camera_alt_rounded,
                                  color: color, size: 18),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(e['event'] as String,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 2),
                                  Row(children: [
                                    const Icon(Icons.location_on_outlined,
                                        color: Color(0xFF90CAF9), size: 12),
                                    const SizedBox(width: 3),
                                    Text(e['city'] as String,
                                        style: const TextStyle(
                                            color: Color(0xFF90CAF9),
                                            fontSize: 11)),
                                  ]),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text('${e['photos']}',
                                    style: TextStyle(
                                        color: color,
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold)),
                                const Text('books',
                                    style: TextStyle(
                                        color: Color(0xFF90CAF9),
                                        fontSize: 10)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            );
          }),
          if (_booksDistribuidos.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Books em Rota com Vendedores',
                style: TextStyle(
                    color: lumoraNeonPurple,
                    fontSize: 15,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            ..._booksDistribuidos.entries.map((sellerEntry) {
              final sellerName = sellerEntry.key;
              final sellerBooks = sellerEntry.value;
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: lumoraSurfaceDark,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: lumoraNeonPurple.withOpacity(0.35)),
                ),
                child: ListTile(
                  onTap: () => _showBooksModal(
                      'Com Vendedor: $sellerName', sellerBooks),
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: lumoraNeonPurple.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.badge_outlined,
                        color: lumoraNeonPurple, size: 20),
                  ),
                  title: Text(
                    sellerName,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14),
                  ),
                  subtitle: Text(
                    'Lotes: ${sellerBooks.map((b) => b['lote']).toSet().join(', ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: lumoraNeonPurple.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${sellerBooks.length} book(s)',
                      style: const TextStyle(
                          color: Color(0xFFE9D5FF),
                          fontWeight: FontWeight.bold,
                          fontSize: 12),
                    ),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ABA 3 — ESTOQUE NÃO-VENDAS
  // ══════════════════════════════════════════════════════════════════════════
  // ABA 3 — ESTOQUE NÃO-VENDAS (REBOLO)
  // ══════════════════════════════════════════════════════════════════════════
  void _showReboloOverviewModal() {
    final totalGeral = _rebolosInStock.length +
        _rebolosAwaitingReturn.length +
        _rebolosInRoute.length +
        _rebolosHistory.length;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                children: [
                  const Icon(Icons.analytics_rounded, color: Color(0xFFEF5350), size: 24),
                  const SizedBox(width: 10),
                  Text('Detalhamento de Rebolos ($totalGeral)',
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 18)),
                ],
              ),
              const SizedBox(height: 16),
              _buildOverviewRow('Disponíveis para Redistribuição', _rebolosInStock.length, Colors.greenAccent, Icons.inventory_2_rounded),
              _buildOverviewRow('Aguardando Devolução do Vendedor', _rebolosAwaitingReturn.length, Colors.orangeAccent, Icons.assignment_return_rounded),
              _buildOverviewRow('Em Rota com Novo Vendedor', _rebolosInRoute.length, Colors.blueAccent, Icons.local_shipping_rounded),
              _buildOverviewRow('Histórico (Vendidas / Descarte)', _rebolosHistory.length, Colors.white70, Icons.history_rounded),
              const SizedBox(height: 20),
              if (_rebolosInStock.isNotEmpty)
                LedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _showBooksModal('Rebolo - Todas Cidades', _rebolosInStock);
                  },
                  icon: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
                  label: Text('Distribuir Fichas Disponíveis (${_rebolosInStock.length})',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: LedButton.styleFrom(backgroundColor: const Color(0xFFEF5350)),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildOverviewRow(String title, int count, Color color, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: const TextStyle(color: Colors.white70, fontSize: 13))),
          Text('$count', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 16)),
        ],
      ),
    );
  }

  Future<void> _showCreateTravelBatchDialog() async {
    if (_travelVirginBooks.isEmpty) return;
    final Set<String> selectedIds = _travelVirginBooks
        .map((e) => e['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final cities = _travelVirginBooks
        .map((e) => (e['city'] ?? '').toString().trim())
        .where((c) => c.isNotEmpty)
        .toSet()
        .toList();
    final nowBr = DateTime.now();
    final dayLabel =
        '${nowBr.day.toString().padLeft(2, '0')}/${nowBr.month.toString().padLeft(2, '0')}';
    final nameCtrl = TextEditingController(
      text: cities.length == 1
          ? 'Lote Em Viagem - ${cities.first} ($dayLabel)'
          : 'Lote Em Viagem ($dayLabel)',
    );
    String? selectedSellerId;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: lumoraSurfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: lumoraNeonPurple.withOpacity(0.5)),
          ),
          title: const Row(
            children: [
              Icon(Icons.flight_takeoff_rounded, color: Color(0xFF00E5FF)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Gerar Novo Lote (Book Virgem)',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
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
                    'Crie um novo lote operacional identificado a partir das fichas "Em Viagem" para distribuir uma nova tentativa de visita (sem contar como Rebolo).',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Nome do Novo Lote *',
                      labelStyle: const TextStyle(color: Color(0xFFD8B4FE)),
                      filled: true,
                      fillColor: lumoraBgDark,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            BorderSide(color: lumoraNeonPurple.withOpacity(0.3)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: lumoraNeonPurple),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    value: selectedSellerId,
                    dropdownColor: lumoraBgDark,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Distribuir para Vendedor (opcional)',
                      labelStyle: const TextStyle(color: Color(0xFFD8B4FE)),
                      filled: true,
                      fillColor: lumoraBgDark,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide:
                            BorderSide(color: lumoraNeonPurple.withOpacity(0.3)),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Manter em Estoque para distribuição'),
                      ),
                      ..._companySellers.map(
                        (s) => DropdownMenuItem<String?>(
                          value: s['id']?.toString(),
                          child: Text(
                            s['name']?.toString() ?? 'Vendedor',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: saving
                        ? null
                        : (val) => setDialogState(() => selectedSellerId = val),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Fichas selecionadas (${selectedIds.length} de ${_travelVirginBooks.length}):',
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  ..._travelVirginBooks.map((item) {
                    final id = item['id']?.toString() ?? '';
                    final name = (item['name'] ?? 'Cliente').toString();
                    final city = (item['city'] ?? 'Sem cidade').toString();
                    final code =
                        (item['visibleCode'] ?? item['sequenceNumber'] ?? '')
                            .toString();
                    final checked = selectedIds.contains(id);
                    return CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: checked,
                      activeColor: lumoraNeonPurple,
                      onChanged: saving
                          ? null
                          : (val) {
                              setDialogState(() {
                                if (val == true) {
                                  selectedIds.add(id);
                                } else {
                                  selectedIds.remove(id);
                                }
                              });
                            },
                      title: Text(
                        '$code · $name',
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      subtitle: Text(
                        city,
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 11),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white60)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: lumoraNeonPurple,
                foregroundColor: Colors.white,
              ),
              onPressed: (saving || selectedIds.isEmpty)
                  ? null
                  : () async {
                      setDialogState(() => saving = true);
                      try {
                        final res = await ApiService().createTravelBookBatch(
                          clientIds: selectedIds.toList(),
                          batchName: nameCtrl.text.trim(),
                          targetSellerId: selectedSellerId,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        await _loadClients();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                res['message']?.toString() ??
                                    'Novo lote Em Viagem gerado com sucesso!',
                              ),
                              backgroundColor: const Color(0xFF10B981),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Erro ao gerar lote: $e'),
                              backgroundColor: Colors.red,
                            ),
                          );
                        }
                      }
                    },
              icon: saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text(saving ? 'Gerando...' : 'Gerar Lote'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStockTab() {
    final totalGeral = _rebolosInStock.length +
        _rebolosAwaitingReturn.length +
        _rebolosInRoute.length +
        _rebolosHistory.length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Resumo total interativo + botão Editar Prazo (padrão 365 dias)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [lumoraBgDark, lumoraSurfaceDark],
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: lumoraNeonPurple.withOpacity(0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: _showReboloOverviewModal,
                  borderRadius: BorderRadius.circular(12),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: lumoraNeonPurple.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.inventory_2_rounded,
                            color: Color(0xFFD8B4FE), size: 26),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Estoque de Não-Vendas (Rebolo)',
                                style: TextStyle(
                                    color: Color(0xFFD8B4FE), fontSize: 12)),
                            Text('$totalGeral fichas',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold)),
                            Text(
                                '${_rebolosInStock.length} disponíveis • ${_rotasRebolo.length} cidades • Prazo: $_reboloValidityDays dias',
                                style: const TextStyle(
                                    color: lumoraNeonPurple, fontSize: 12)),
                          ],
                        ),
                      ),
                      const Column(
                        children: [
                          Icon(Icons.touch_app_rounded,
                              color: Color(0xFFD8B4FE), size: 20),
                          SizedBox(height: 2),
                          Text('Toque para\nver detalhes',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: Color(0xFFD8B4FE), fontSize: 10)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        children: const [
                          _ReboloLegendChip(color: Color(0xFF22C55E), label: 'Verde 1/3'),
                          _ReboloLegendChip(color: Color(0xFFF59E0B), label: 'Amarelo 2/3'),
                          _ReboloLegendChip(color: Color(0xFFEF4444), label: 'Vermelho 3/3+'),
                        ],
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showEditReboloValidityDialog,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE9D5FF),
                        side: BorderSide(color: lumoraNeonPurple.withOpacity(0.6)),
                        backgroundColor: lumoraBgDark,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.tune_rounded,
                          size: 16, color: lumoraNeonPurple),
                      label: const Text('Editar Prazo',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Seletor de Categorias
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildReboloCategoryChip('Disponíveis (${_rebolosInStock.length})', 0, Colors.greenAccent),
                const SizedBox(width: 8),
                _buildReboloCategoryChip(
                  'Aguardando Devolução (${_pendingReturnsSummary?['totalPending'] ?? _rebolosAwaitingReturn.length})',
                  1,
                  Colors.orangeAccent,
                ),
                const SizedBox(width: 8),
                _buildReboloCategoryChip('Em Rota (${_rebolosInRoute.length})', 2, Colors.blueAccent),
                const SizedBox(width: 8),
                _buildReboloCategoryChip('Histórico (${_rebolosHistory.length})', 3, Colors.white60),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Conteúdo de acordo com a categoria selecionada
          if (_selectedReboloTab == 0) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Disponíveis por Cidade',
                    style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                if (_rebolosInStock.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _showBooksModal('Rebolo - Todas Cidades', _rebolosInStock),
                    icon: const Icon(Icons.send_rounded, color: Color(0xFFCE93D8), size: 16),
                    label: const Text('Distribuir Lote',
                        style: TextStyle(color: Color(0xFFCE93D8), fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_rotasRebolo.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('Nenhuma ficha de rebolo disponível para redistribuição no momento.',
                      style: TextStyle(color: Colors.white54)),
                ),
              )
            else
              ..._rotasRebolo.map((c) => _buildCityStockCard(c)),
          ] else if (_selectedReboloTab == 1) ...[
            _buildPendingReturnsSection(),
          ] else if (_selectedReboloTab == 2) ...[
            const Text('Fichas de Rebolo Distribuídas em Rota',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            if (_rebolosInRoute.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('Nenhuma ficha de rebolo em rota com vendedor.',
                      style: TextStyle(color: Colors.white54)),
                ),
              )
            else
              ..._rebolosInRoute.map((b) => _buildReboloTile(b, const Color(0xFF42A5F5))),
          ] else ...[
            const Text('Histórico de Rebolos (Vendidas e Descarte)',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            if (_rebolosHistory.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text('Nenhum registro histórico de rebolo encontrado.',
                      style: TextStyle(color: Colors.white54)),
                ),
              )
            else
              ..._rebolosHistory.map((b) => _buildReboloTile(b, const Color(0xFFAB47BC))),
          ],
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildPendingReturnsSection() {
    final summary = _pendingReturnsSummary ?? {};
    final groups = (summary['groups'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        [];
    final totalPending =
        int.tryParse((summary['totalPending'] ?? _rebolosAwaitingReturn.length).toString()) ??
            0;
    final totalScanned =
        int.tryParse((summary['totalScanned'] ?? 0).toString()) ?? 0;
    final totalExpected =
        int.tryParse((summary['totalExpected'] ?? totalPending).toString()) ??
            totalPending;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: lumoraSurfaceDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: lumoraNeonPurple.withOpacity(0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFA726).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.qr_code_scanner_rounded,
                        color: Color(0xFFFFA726), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Conferência Física na Base',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          totalExpected > 0
                              ? 'Bipados $totalScanned de $totalExpected · Faltam $totalPending'
                              : 'Nenhum book pendente de devolução física.',
                          style: const TextStyle(
                              color: Color(0xFFD8B4FE), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _openReturnQrScannerModal,
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: const Text('Bipar QR Code',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: lumoraNeonPurple,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _showReceiveReturnDialog,
                    icon: const Icon(Icons.keyboard_alt_outlined,
                        size: 16, color: Color(0xFFD8B4FE)),
                    label: const Text('Digitar',
                        style: TextStyle(
                            color: Color(0xFFD8B4FE),
                            fontWeight: FontWeight.bold)),
                    style: OutlinedButton.styleFrom(
                      side:
                          BorderSide(color: lumoraNeonPurple.withOpacity(0.5)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (groups.isNotEmpty)
          ...groups.map((g) {
            final sellerName = (g['sellerName'] ?? 'Vendedor').toString();
            final batchName = (g['batchName'] ?? 'Sem Lote').toString();
            final gScanned =
                int.tryParse((g['scannedCount'] ?? 0).toString()) ?? 0;
            final gExpected =
                int.tryParse((g['totalExpected'] ?? 0).toString()) ?? 0;
            final gPending =
                int.tryParse((g['pendingCount'] ?? 0).toString()) ?? 0;
            final items = (g['items'] as List?)
                    ?.whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList() ??
                [];

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1A2E),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: const Color(0xFFFFA726).withOpacity(0.45)),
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
                              sellerName,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14),
                            ),
                            Text(
                              'Lote: $batchName',
                              style: const TextStyle(
                                  color: Colors.white60, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFA726).withOpacity(0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFFA726)),
                        ),
                        child: Text(
                          'Bipados $gScanned de $gExpected · Faltam $gPending',
                          style: const TextStyle(
                              color: Color(0xFFFFA726),
                              fontSize: 11,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...items.map((item) {
                    final code = (item['visibleCode'] ??
                            item['sequenceNumber'] ??
                            'S/N')
                        .toString();
                    final clientName = (item['name'] ?? 'Cliente').toString();
                    final reason =
                        (item['nonSaleReason'] ?? 'Não-venda').toString();
                    final routingLabel =
                        (item['expectedRoutingLabel'] ?? 'Rebolo').toString();
                    final rawClient = item['rawClientData'] is Map
                        ? Map<String, dynamic>.from(item['rawClientData'] as Map)
                        : item;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: lumoraBgDark,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$code · $clientName',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.5),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$reason → $routingLabel',
                                  style: const TextStyle(
                                      color: Color(0xFFD8B4FE), fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Confirmar recebimento físico',
                            icon: const Icon(Icons.qr_code_2_rounded,
                                color: Color(0xFF22C55E), size: 20),
                            onPressed: () {
                              final scanTarget = (item['id'] ??
                                      item['uuid'] ??
                                      item['sequenceNumber'] ??
                                      '')
                                  .toString();
                              if (scanTarget.isNotEmpty) {
                                _processPhysicalReturnScan(scanTarget);
                              }
                            },
                          ),
                          AdminUniversalFichaMenu(
                            client: rawClient,
                            onActionDone: _loadClients,
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            );
          })
        else if (_rebolosAwaitingReturn.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text('Nenhuma ficha aguardando devolução no momento.',
                  style: TextStyle(color: Colors.white54)),
            ),
          )
        else
          ..._rebolosAwaitingReturn
              .map((b) => _buildReboloTile(b, const Color(0xFFFFA726))),
      ],
    );
  }

  Widget _buildReboloCategoryChip(String label, int index, Color accentColor) {
    final isSelected = _selectedReboloTab == index;
    return ChoiceChip(
      label: Text(label,
          style: TextStyle(
              color: isSelected ? Colors.white : Colors.white60,
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
      selected: isSelected,
      selectedColor: accentColor.withOpacity(0.3),
      backgroundColor: const Color(0xFF1A1A2E),
      side: BorderSide(color: isSelected ? accentColor : Colors.white12),
      onSelected: (_) => setState(() => _selectedReboloTab = index),
    );
  }

  Future<void> _showEditReboloValidityDialog() async {
    final ctrl = TextEditingController(text: _reboloValidityDays.toString());
    bool saving = false;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: lumoraSurfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: lumoraNeonPurple.withOpacity(0.45)),
          ),
          title: Row(
            children: const [
              Icon(Icons.timer_outlined, color: lumoraNeonPurple),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Editar Prazo de Validade (Rebolo)',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Defina em dias o prazo de validade das fichas no Rebolo (padrão 365 dias). O semáforo divide o período automaticamente em 3 terços proporcionais (Verde / Amarelo / Vermelho).',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                decoration: InputDecoration(
                  labelText: 'Prazo em dias (1 a 3650)',
                  labelStyle: const TextStyle(color: Color(0xFFD8B4FE)),
                  filled: true,
                  fillColor: lumoraBgDark,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        BorderSide(color: lumoraNeonPurple.withOpacity(0.3)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: lumoraNeonPurple, width: 1.5),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white60)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: lumoraNeonPurple,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              icon: saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.save_rounded, size: 18),
              label: Text(saving ? 'Salvando...' : 'Salvar Prazo'),
              onPressed: saving
                  ? null
                  : () async {
                      final parsed = int.tryParse(ctrl.text.trim());
                      if (parsed == null || parsed < 1 || parsed > 3650) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Informe um número inteiro entre 1 e 3650 dias.'),
                            backgroundColor: Colors.redAccent,
                          ),
                        );
                        return;
                      }
                      setDialogState(() => saving = true);
                      try {
                        await ApiService().updateReboloValidityDays(parsed);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          setState(() => _reboloValidityDays = parsed);
                          _loadClients();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                  'Prazo do Rebolo atualizado para $parsed dias.'),
                              backgroundColor: const Color(0xFF00C853),
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Erro ao atualizar prazo: $e'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  Map<String, dynamic> _computeReboloValidityMetrics(Map<String, dynamic> b) {
    final int validityDays = _reboloValidityDays > 0
        ? _reboloValidityDays
        : (int.tryParse((b['reboloValidityDays'] ?? '365').toString()) ?? 365);

    final rawEnteredAt = b['reboloEnteredAt']?.toString();
    DateTime? enteredAt =
        rawEnteredAt != null ? DateTime.tryParse(rawEnteredAt) : null;
    if (enteredAt == null) {
      final serverValidity = b['reboloValidity'];
      if (serverValidity is Map && serverValidity['enteredAt'] != null) {
        enteredAt = DateTime.tryParse(serverValidity['enteredAt'].toString());
      }
    }
    enteredAt ??= DateTime.now();

    final now = DateTime.now();
    final totalMs = validityDays * Duration.millisecondsPerDay;
    final elapsedMs = now.difference(enteredAt).inMilliseconds.clamp(0, totalMs * 10);
    final expiresAt = enteredAt.add(Duration(days: validityDays));
    final remainingMs = expiresAt.difference(now).inMilliseconds;
    final remainingDays = (remainingMs / Duration.millisecondsPerDay).ceil();
    final isExpired = remainingMs <= 0;
    final rawRatio = totalMs > 0 ? elapsedMs / totalMs : 1.0;
    final double progressRatio = rawRatio.clamp(0.0, 1.0).toDouble();

    Color zoneColor;
    String zoneLabel;
    if (isExpired || rawRatio >= 2 / 3) {
      zoneColor = const Color(0xFFEF4444);
      zoneLabel = isExpired ? 'Vencido' : 'Vermelho (3/3)';
    } else if (rawRatio >= 1 / 3) {
      zoneColor = const Color(0xFFF59E0B);
      zoneLabel = 'Amarelo (2/3)';
    } else {
      zoneColor = const Color(0xFF22C55E);
      zoneLabel = 'Verde (1/3)';
    }

    final countdownLabel = isExpired
        ? 'Vencido há ${remainingDays.abs()}d · Prazo ${validityDays}d'
        : 'Faltam ${remainingDays}d de ${validityDays}d';

    return {
      'zoneColor': zoneColor,
      'zoneLabel': zoneLabel,
      'progressRatio': progressRatio,
      'countdownLabel': countdownLabel,
    };
  }

  Widget _buildReboloTile(Map<String, dynamic> b, Color color) {
    final clientName = (b['client'] ?? b['cliente'] ?? b['name'] ?? 'Cliente').toString();
    final seq = (b['seq'] ?? b['ficha'] ?? b['sequenceNumber'] ?? '-').toString();
    final city = (b['city'] ?? 'Sem Cidade').toString();
    final lote = (b['lote'] ?? 'Rebolo').toString();
    final sellerName = b['assignedSeller']?['name']?.toString() ?? 'Não atribuído';
    final originSellerName = b['originSellerName']?.toString();
    final reason = (b['reason'] ?? b['bookStatus'] ?? '').toString();
    final rawClient = b['rawClientData'] is Map
        ? Map<String, dynamic>.from(b['rawClientData'] as Map)
        : b;

    final validity = _computeReboloValidityMetrics(b);
    final Color zoneColor = validity['zoneColor'] as Color;
    final String zoneLabel = validity['zoneLabel'] as String;
    final double progressRatio = validity['progressRatio'] as double;
    final String countdownLabel = validity['countdownLabel'] as String;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lumoraSurfaceDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: zoneColor.withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: color.withOpacity(0.18),
                child: Text(seq,
                    style: TextStyle(
                        color: color, fontSize: 11, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(clientName,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13)),
                    const SizedBox(height: 2),
                    Text('Lote origem: $lote | Cidade: $city',
                        style: const TextStyle(color: Color(0xFFD8B4FE), fontSize: 11)),
                    Text(
                        'Vendedor atual: $sellerName${originSellerName != null && originSellerName != sellerName ? ' · Origem: $originSellerName' : ''}',
                        style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    if (reason.isNotEmpty)
                      Text('Motivo: $reason',
                          style: TextStyle(color: color, fontSize: 11)),
                  ],
                ),
              ),
              AdminUniversalFichaMenu(
                client: rawClient,
                onActionDone: _loadClients,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: zoneColor.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: zoneColor.withOpacity(0.6)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: zoneColor),
                    const SizedBox(width: 5),
                    Text(
                      zoneLabel,
                      style: TextStyle(
                          color: zoneColor,
                          fontSize: 10,
                          fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  countdownLabel,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progressRatio,
              minHeight: 5,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(zoneColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCityStockCard(Map<String, dynamic> cityData) {
    final total = (cityData['total'] ?? (cityData['fichas'] as List?)?.length ?? (cityData['books'] as List?)?.length ?? 0) as int;
    final city = (cityData['city'] ?? cityData['title'] ?? 'Sem Cidade').toString();
    final fichas = (cityData['fichas'] ?? cityData['books'] ?? []) as List;
    const maxRef = 50;
    final barPct = (total / maxRef).clamp(0.0, 1.0);

    Color urgencyColor;
    if (total >= 20) {
      urgencyColor = const Color(0xFFEF5350);
    } else if (total >= 10) {
      urgencyColor = const Color(0xFFFFA726);
    } else {
      urgencyColor = const Color(0xFF66BB6A);
    }

    return GestureDetector(
      onTap: () => _showStockBottomSheet(city, fichas),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: urgencyColor.withOpacity(0.25), width: 1),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: urgencyColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.location_city_rounded,
                      color: urgencyColor, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(city,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15)),
                      const SizedBox(height: 2),
                      Text('${fichas.length} fichas detalhadas disponíveis',
                          style: const TextStyle(
                              color: Color(0xFF90CAF9), fontSize: 11)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('$total',
                        style: TextStyle(
                            color: urgencyColor,
                            fontSize: 26,
                            fontWeight: FontWeight.bold)),
                    const Text('não-vendas',
                        style:
                            TextStyle(color: Color(0xFF90CAF9), fontSize: 10)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      children: [
                        Container(
                            height: 6, color: Colors.white.withOpacity(0.08)),
                        FractionallySizedBox(
                          widthFactor: barPct,
                          child: Container(height: 6, color: urgencyColor),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(Icons.chevron_right_rounded,
                    color: Color(0xFF90CAF9), size: 18),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showStockBottomSheet(String city, List fichas) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _StockBottomSheet(
        city: city,
        fichas: fichas,
        onDistribute: () {
          Navigator.pop(context);
          final books = fichas.map((f) => Map<String, dynamic>.from(f as Map)).toList();
          _showBooksModal('Rebolo - $city', books);
        },
      ),
    );
  }

  void _scanAndDistributeBooks({bool isRebolo = false}) {
    showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF1A1A2E),
        builder: (context) {
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.8,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text('Leitura de Saída (QR Code)',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold)),
                ),
                Expanded(
                  child: MobileScanner(
                    onDetect: (capture) {
                      final List<Barcode> barcodes = capture.barcodes;
                      if (barcodes.isNotEmpty) {
                        final code = barcodes.first.rawValue;
                        if (code != null) {
                          Navigator.pop(context);
                          _assignBookToSellerDialog(code, isRebolo);
                        }
                      }
                    },
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.all(16.0),
                  child: Text('Aponte a câmera para o QR Code impresso no book',
                      style: TextStyle(color: Colors.white70)),
                )
              ],
            ),
          );
        });
  }

  void _assignBookToSellerDialog(String qrCode, bool isRebolo) {
    String? selectedSeller;
    showDialog(
        context: context,
        builder: (context) {
          return StatefulBuilder(builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E1E2C),
              title: const Text('Atribuir via QR Code',
                  style: TextStyle(color: Colors.white)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ficha/Book: $qrCode',
                      style: const TextStyle(
                          color: Color(0xFFCE93D8),
                          fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  const Text('Selecione o Vendedor:',
                      style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                        color: Colors.white10,
                        borderRadius: BorderRadius.circular(8)),
                    child: DropdownButton<String>(
                      value: selectedSeller,
                      items: _companySellers
                          .map((seller) =>
                              _buildSellerDropdownItemWithAdvanceAlert(seller))
                          .toList(),
                      onChanged: (v) {
                        setDialogState(() => selectedSeller = v);
                      },
                      dropdownColor: const Color(0xFF1E1E2C),
                      isExpanded: true,
                      underline: const SizedBox(),
                      hint: const Text('Selecionar',
                          style: TextStyle(color: Colors.white54)),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar',
                        style: TextStyle(color: Colors.white54))),
                LedButton(
                  onPressed: selectedSeller == null
                      ? null
                      : () {
                          Navigator.pop(context);
                          _distribuirBookPorQR(
                              qrCode, selectedSeller!, isRebolo);
                        },
                  style: LedButton.styleFrom(
                      backgroundColor: const Color(0xFFCE93D8)),
                  child: const Text('Confirmar',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          });
        });
  }

  Future<void> _distribuirBookPorQR(
      String qr, String sellerId, bool isRebolo) async {
    try {
      await ApiService().assignSeller(qr, sellerId);
      await _loadClients(); // Atualiza a tela com o novo status
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Book distribuído com sucesso!'),
          backgroundColor: Colors.green));
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erro ao atribuir: $e'), backgroundColor: Colors.red));
    }
  }

  void _printBatch(String seller, bool isRebolo) async {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Preparando lote de ${isRebolo ? "rebolos" : "books"} de $seller...')));
    final books =
        isRebolo ? _rebolosDistribuidos[seller] : _booksDistribuidos[seller];
    if (books != null && books.isNotEmpty) {
      final clients = books
          .map((b) => b['rawClientData'])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (clients.isNotEmpty) {
        await PdfGenerator.printBatch(clients, seller);
      }
    }
  }

  void _printItem(Map<String, dynamic> book, bool isRebolo) async {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Imprimindo unidade: ${book['ficha']}...")));
    if (book['rawClientData'] != null) {
      await PdfGenerator.printFicha(book['rawClientData']);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Dados do cliente incompletos para impressão.")));
    }
  }

  Widget _loteCard(String title, String subtitle, Color color,
      {Widget? trailing}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: TextStyle(color: color, fontWeight: FontWeight.bold)),
              Text(subtitle, style: const TextStyle(color: Colors.white)),
            ],
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _buildRotasInteligentes({bool isRebolo = false}) {
    return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                      isRebolo
                          ? 'Rotas de Rebolo (Revisita)'
                          : 'Rotas Inteligentes (Manual)',
                      style: const TextStyle(
                          color: Color(0xFFCE93D8),
                          fontSize: 18,
                          fontWeight: FontWeight.bold)),
                ),
                LedButton.icon(
                  onPressed: () => _showNovaRotaDialog(isRebolo),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Nova Rota'),
                  style:
                      LedButton.styleFrom(backgroundColor: Colors.blueAccent),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
                isRebolo
                    ? 'Organize os rebolos em rotas manuais para revisitas.'
                    : 'Organize os books prontos em rotas manuais.',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
            const SizedBox(height: 16),
            if ((isRebolo ? _rebolosNaoAtribuidos : _booksNaoAtribuidos)
                .isNotEmpty)
              _buildNaoAtribuidosSection(isRebolo),
            const SizedBox(height: 8),
            ...(isRebolo ? _rotasRebolo : _rotasManuais)
                .map((rota) => _buildRotaCard(rota, isRebolo)),
            const SizedBox(height: 24),
            const Divider(color: Colors.white24),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                      isRebolo
                          ? 'Malotes de Revisita (Saída)'
                          : 'Malotes dos Vendedores (Saída)',
                      style: const TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 18,
                          fontWeight: FontWeight.bold)),
                ),
                LedButton(
                  onPressed: () => _scanAndDistributeBooks(isRebolo: isRebolo),
                  icon: Icons.qr_code_scanner,
                  text: 'Escanear QR',
                ),
              ],
            ),
            const SizedBox(height: 16),
            if ((isRebolo ? _rebolosDistribuidos : _booksDistribuidos).isEmpty)
              Text(
                  isRebolo
                      ? 'Nenhum rebolo distribuído ainda.'
                      : 'Nenhum book distribuído ainda.',
                  style: const TextStyle(color: Colors.white54)),
            ...(isRebolo ? _rebolosDistribuidos : _booksDistribuidos)
                .entries
                .map((e) => _buildMaloteCard(e.key, e.value, isRebolo)),
          ],
        ));
  }

  Widget _buildNaoAtribuidosSection(bool isRebolo) {
    final list = isRebolo ? _rebolosNaoAtribuidos : _booksNaoAtribuidos;
    final count = list.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.orangeAccent.withOpacity(0.5)),
        borderRadius: BorderRadius.circular(12),
        color: Colors.orangeAccent.withOpacity(0.05),
      ),
      child: ExpansionTile(
        title: Text('${isRebolo ? "Rebolos" : "Books"} Não Atribuídos ($count)',
            style: const TextStyle(
                color: Colors.orangeAccent, fontWeight: FontWeight.bold)),
        iconColor: Colors.orangeAccent,
        collapsedIconColor: Colors.orangeAccent,
        children: list.map((b) => _buildBookTile(b, null, isRebolo)).toList(),
      ),
    );
  }

  Widget _buildRotaCard(Map<String, dynamic> rota, bool isRebolo) {
    final List books = rota['books'] as List;
    return LedCard(
      color: Colors.white.withOpacity(0.05),
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ExpansionTile(
        title: Row(
          children: [
            const Icon(Icons.map_rounded, color: Colors.blueAccent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${rota['title']} (${books.length} Books)',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        iconColor: Colors.white,
        collapsedIconColor: Colors.white70,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.black12,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => _showRenomearRotaDialog(rota, isRebolo),
                  icon: const Icon(Icons.edit, color: Colors.white70, size: 16),
                  label: const Text('Renomear',
                      style: TextStyle(color: Colors.white70)),
                ),
                TextButton.icon(
                  onPressed: () => _atribuirRotaInteiraDialog(rota, isRebolo),
                  icon: const Icon(Icons.local_shipping,
                      color: Colors.greenAccent, size: 16),
                  label: const Text('Atribuir Rota',
                      style: TextStyle(color: Colors.greenAccent)),
                ),
                TextButton.icon(
                  onPressed: () => _excluirRota(rota, isRebolo),
                  icon: const Icon(Icons.delete_outline,
                      color: Colors.redAccent, size: 16),
                  label: const Text('Excluir Rota',
                      style: TextStyle(color: Colors.redAccent)),
                ),
              ],
            ),
          ),
          ...books.map((b) => _buildBookTile(b, rota['id'], isRebolo)),
        ],
      ),
    );
  }

  Widget _buildBookTile(
      Map<String, dynamic> book, String? rotaId, bool isRebolo) {
    final rawClient = book['rawClientData'] is Map
        ? Map<String, dynamic>.from(book['rawClientData'] as Map)
        : book;
    final String? sellerName = book['assignedSellerName']?.toString() ??
        rawClient['assignedSeller']?['name']?.toString();
    final String trackingLabel = book['trackingLocationLabel']?.toString() ??
        (sellerName != null && sellerName.isNotEmpty
            ? 'Com vendedor: $sellerName'
            : 'Em Lote: ${book['lote']}');
    final bool isWithSeller = sellerName != null && sellerName.isNotEmpty;
    final bool canDeleteIncomplete =
        isClientEligibleForIncompleteDeletion(rawClient);

    return ListTile(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => SellerClientDetailScreen(
              clientData: rawClient,
              isFotografo: true,
            ),
          ),
        );
      },
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      title: Text(book['cliente'] as String,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 8.0),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _trackingChip(
              trackingLabel,
              isWithSeller ? lumoraNeonPurple : const Color(0xFF38BDF8),
            ),
            _chip('Ficha: ${book['ficha']}'),
            _chip('Lote: ${book['lote']}'),
            _chip('QR: ${book['qr']}'),
          ],
        ),
      ),
      trailing: PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert, color: Colors.white70),
        color: lumoraSurfaceDark,
        onSelected: (val) {
          if (val == 'ver_ficha') {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SellerClientDetailScreen(
                  clientData: rawClient,
                  isFotografo: true,
                  isAdmin: true,
                ),
              ),
            ).then((_) => _loadClients());
          } else if (val == 'atribuir_vendedor') {
            _atribuirBookDialog(book, rotaId, isRebolo);
          } else if (val == 'historico_rastreamento') {
            _showBookTrackingHistoryDialog(rawClient);
          } else if (val == 'editar_ficha') {
            showAdminEditFichaDialog(context, rawClient, _loadClients);
          } else if (val == 'mover_ficha') {
            showAdminMoveFichaDialog(context, rawClient, _loadClients);
          } else if (val == 'excluir_incompleta') {
            confirmAdminDeleteIncompleteFicha(context, rawClient, _loadClients);
          } else if (val == 'desatribuir') {
            _moverBook(book, rotaId, null, isRebolo);
          } else {
            _moverBook(book, rotaId, val, isRebolo); // val is the new rotaId
          }
        },
        itemBuilder: (context) {
          List<PopupMenuEntry<String>> items = [];

          items.add(const PopupMenuItem(
              value: 'ver_ficha',
              child: Text('Ver Ficha',
                  style: TextStyle(color: Colors.white))));
          items.add(const PopupMenuItem(
              value: 'historico_rastreamento',
              child: Text('Histórico / Rastreamento',
                  style: TextStyle(color: Color(0xFF38BDF8)))));
          items.add(const PopupMenuItem(
              value: 'editar_ficha',
              child: Text('Editar Dados da Ficha',
                  style: TextStyle(color: Color(0xFFD8B4FE)))));
          items.add(const PopupMenuItem(
              value: 'mover_ficha',
              child: Text('Mover entre Lote / Vendedor',
                  style: TextStyle(color: lumoraNeonPurple))));
          if (canDeleteIncomplete) {
            items.add(const PopupMenuItem(
                value: 'excluir_incompleta',
                child: Text('Excluir Ficha Definitivamente',
                    style: TextStyle(color: Colors.redAccent))));
          }
          items.add(const PopupMenuDivider());

          items.add(const PopupMenuItem(
              value: 'atribuir_vendedor',
              child: Text('Atribuir a Vendedor',
                  style: TextStyle(color: Colors.greenAccent))));
          items.add(const PopupMenuDivider());

          if (rotaId != null) {
            items.add(const PopupMenuItem(
                value: 'desatribuir',
                child: Text('Mover para Não Atribuídos',
                    style: TextStyle(color: Colors.orangeAccent))));
          }
          for (var r in (isRebolo ? _rotasRebolo : _rotasManuais)) {
            if (r['id'] != rotaId) {
              items.add(PopupMenuItem(
                  value: r['id'],
                  child: Text('Mover para ${r['title']}',
                      style: const TextStyle(color: Colors.white))));
            }
          }
          return items;
        },
      ),
    );
  }

  Future<void> _showBookTrackingHistoryDialog(
      Map<String, dynamic> rawClient) async {
    final clientId = rawClient['id']?.toString() ?? '';
    if (clientId.isEmpty) return;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: lumoraSurfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: lumoraNeonPurple.withOpacity(0.5)),
          ),
          title: Row(
            children: [
              const Icon(Icons.timeline_rounded, color: Color(0xFF38BDF8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Rastreamento • ${rawClient['visibleCode'] ?? rawClient['sequenceNumber'] ?? rawClient['name'] ?? 'Ficha'}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(dialogCtx),
                icon: const Icon(Icons.close, color: Colors.white54, size: 20),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: FutureBuilder<Map<String, dynamic>>(
              future: ApiService().getBookTrackingHistory(clientId),
              builder: (_, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: CircularProgressIndicator(color: lumoraNeonPurple),
                    ),
                  );
                }
                if (snap.hasError) {
                  return Text(
                    'Erro ao carregar histórico: ${snap.error}',
                    style: const TextStyle(color: Colors.redAccent),
                  );
                }
                final data = snap.data ?? {};
                final currentLoc =
                    data['trackingLocationLabel']?.toString() ?? 'Desconhecido';
                final transfers = (data['transfers'] as List?) ?? [];
                final timeline = (data['timeline'] as List?) ?? [];

                String fmtTs(dynamic rawTs) {
                  if (rawTs == null) return '';
                  final parsed = DateTime.tryParse(rawTs.toString());
                  if (parsed == null) return rawTs.toString();
                  final br = parsed.toUtc().subtract(const Duration(hours: 3));
                  String two(int n) => n.toString().padLeft(2, '0');
                  return '${two(br.day)}/${two(br.month)}/${br.year} ${two(br.hour)}:${two(br.minute)} (-03:00)';
                }

                return SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _trackingChip(currentLoc, lumoraNeonPurple),
                      const SizedBox(height: 14),
                      const Text(
                        'Trocas entre Vendedores',
                        style: TextStyle(
                            color: Color(0xFFD8B4FE),
                            fontSize: 13,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      if (transfers.isEmpty)
                        const Text(
                          'Nenhuma troca direta registrada até o momento.',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        )
                      else
                        ...transfers.map((tr) {
                          final m = Map<String, dynamic>.from(tr as Map);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.05),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: lumoraNeonPurple.withOpacity(0.3)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${m['fromSellerName'] ?? 'Origem'} → ${m['toSellerName'] ?? 'Destino'}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Por: ${m['initiatedByName'] ?? 'Sistema'} • ${fmtTs(m['createdAt'])}',
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11),
                                ),
                                if ((m['reason'] ?? '').toString().isNotEmpty)
                                  Text(
                                    'Motivo: ${m['reason']}',
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 11),
                                  ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 12),
                      const Text(
                        'Linha do Tempo Completa',
                        style: TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 13,
                            fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      if (timeline.isEmpty)
                        const Text(
                          'Sem eventos de linha do tempo.',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        )
                      else
                        ...timeline.map((ev) {
                          final m = Map<String, dynamic>.from(ev as Map);
                          final meta = m['metadata'] is Map
                              ? Map<String, dynamic>.from(m['metadata'] as Map)
                              : <String, dynamic>{};
                          final action = m['action']?.toString() ?? '';
                          final subtitle = meta['fromSellerName'] != null &&
                                  meta['toSellerName'] != null
                              ? '${meta['fromSellerName']} → ${meta['toSellerName']}'
                              : '${m['previousStatus'] ?? '-'} → ${m['newStatus'] ?? '-'}';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '• [$action] $subtitle (${fmtTs(m['timestamp'])})',
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 11),
                            ),
                          );
                        }),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _trackingChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: color, fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
          color: Colors.white12, borderRadius: BorderRadius.circular(4)),
      child: Text(text,
          style: const TextStyle(color: Colors.white70, fontSize: 10)),
    );
  }

  void _showNovaRotaDialog(bool isRebolo) {
    final ctrl = TextEditingController();
    showDialog(
        context: context,
        builder: (context) => AlertDialog(
              backgroundColor: const Color(0xFF1E1E2C),
              title: const Text('Nova Rota',
                  style: TextStyle(color: Colors.white)),
              content: TextField(
                controller: ctrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                    hintText: 'Nome da Rota',
                    hintStyle: TextStyle(color: Colors.white54)),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar',
                        style: TextStyle(color: Colors.white54))),
                LedButton(
                  onPressed: () {
                    if (ctrl.text.isNotEmpty) {
                      setState(() {
                        (isRebolo ? _rotasRebolo : _rotasManuais).add({
                          'id': 'r_${DateTime.now().millisecondsSinceEpoch}',
                          'title': ctrl.text,
                          'books': [],
                        });
                      });
                      Navigator.pop(context);
                    }
                  },
                  style: LedButton.styleFrom(
                      backgroundColor: const Color(0xFFCE93D8)),
                  child: const Text('Criar',
                      style: TextStyle(color: Colors.white)),
                )
              ],
            ));
  }

  void _showRenomearRotaDialog(Map<String, dynamic> rota, bool isRebolo) {
    final ctrl = TextEditingController(text: rota['title']);
    showDialog(
        context: context,
        builder: (context) => AlertDialog(
              backgroundColor: const Color(0xFF1E1E2C),
              title: const Text('Renomear Rota',
                  style: TextStyle(color: Colors.white)),
              content: TextField(
                controller: ctrl,
                style: const TextStyle(color: Colors.white),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar',
                        style: TextStyle(color: Colors.white54))),
                LedButton(
                  onPressed: () {
                    if (ctrl.text.isNotEmpty) {
                      setState(() {
                        rota['title'] = ctrl.text;
                      });
                      Navigator.pop(context);
                    }
                  },
                  style: LedButton.styleFrom(
                      backgroundColor: const Color(0xFFCE93D8)),
                  child: const Text('Salvar',
                      style: TextStyle(color: Colors.white)),
                )
              ],
            ));
  }

  void _excluirRota(Map<String, dynamic> rota, bool isRebolo) {
    setState(() {
      if (isRebolo) {
        _rebolosNaoAtribuidos.addAll(List.from(rota['books']));
        _rotasRebolo.removeWhere((r) => r['id'] == rota['id']);
      } else {
        _booksNaoAtribuidos.addAll(List.from(rota['books']));
        _rotasManuais.removeWhere((r) => r['id'] == rota['id']);
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Rota excluída. ${isRebolo ? "Rebolos" : "Books"} movidos para Não Atribuídos.')));
  }

  Widget _buildMaloteCard(
      String seller, List<Map<String, dynamic>> books, bool isRebolo) {
    return LedCard(
      color: Colors.greenAccent.withOpacity(0.05),
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.greenAccent.withOpacity(0.3))),
      child: ExpansionTile(
        title: Row(
          children: [
            const Icon(Icons.person, color: Colors.greenAccent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  '$seller (${books.length} ${isRebolo ? "Rebolos" : "Books"})',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              icon: const Icon(Icons.print, color: Colors.white70, size: 20),
              tooltip: 'Imprimir Lote',
              onPressed: () => _printBatch(seller, isRebolo),
            ),
          ],
        ),
        iconColor: Colors.white,
        collapsedIconColor: Colors.white70,
        children: books
            .map((b) => ListTile(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SellerClientDetailScreen(
                          clientData: b['rawClientData'] ?? b,
                          isFotografo: true,
                        ),
                      ),
                    );
                  },
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
                  title: Text(b['cliente'] as String,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 13)),
                  subtitle: Text('Ficha: ${b['ficha']} | Lote: ${b['lote']}',
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 11)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.print,
                            color: Colors.blueAccent, size: 18),
                        tooltip: 'Imprimir Ficha',
                        onPressed: () => _printItem(b, isRebolo),
                      ),
                      IconButton(
                        icon: const Icon(Icons.settings_backup_restore,
                            color: Colors.orangeAccent, size: 18),
                        tooltip: 'Forçar Resgate pro Estoque',
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (_) => AlertDialog(
                              backgroundColor: const Color(0xFF1A1A2E),
                              title: const Text('Forçar Resgate?',
                                  style: TextStyle(color: Colors.white)),
                              content: const Text(
                                  'Isso removerá a ficha deste vendedor imediatamente e a devolverá para o estoque. Deseja continuar?',
                                  style: TextStyle(color: Colors.white70)),
                              actions: [
                                TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, false),
                                    child: const Text('Cancelar')),
                                TextButton(
                                    onPressed: () =>
                                        Navigator.pop(context, true),
                                    child: const Text('Resgatar',
                                        style: TextStyle(
                                            color: Colors.orangeAccent))),
                              ],
                            ),
                          );
                          if (confirm == true) {
                            try {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Resgatando ficha...')));
                              final fichaId =
                                  b['rawClientData']?['id'] ?? b['id'];
                              if (isRebolo) {
                                await ApiService()
                                    .forceReturnReboloStock(fichaId);
                              } else {
                                await ApiService().forceReturnToStock(fichaId);
                              }
                              _loadClients(); // Reload from backend
                              if (mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'Ficha resgatada com sucesso!'),
                                        backgroundColor: Colors.green));
                            } catch (e) {
                              if (mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text('Erro ao resgatar: $e'),
                                        backgroundColor: Colors.red));
                            }
                          }
                        },
                      ),
                    ],
                  ),
                ))
            .toList(),
      ),
    );
  }

  void _atribuirRotaInteiraDialog(Map<String, dynamic> rota, bool isRebolo) {
    String? selectedSeller;
    showDialog(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
                  backgroundColor: const Color(0xFF1E1E2C),
                  title: const Text('Atribuir Rota Inteira',
                      style: TextStyle(color: Colors.white)),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          'Rota: ${rota['title']} (${(rota['books'] as List).length} ${isRebolo ? "rebolos" : "books"})',
                          style: const TextStyle(color: Colors.white70)),
                      const SizedBox(height: 16),
                      DropdownButton<String>(
                        value: selectedSeller,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF1E1E2C),
                        hint: const Text('Selecione o Vendedor',
                            style: TextStyle(color: Colors.white54)),
                        items: _companySellers
                            .map((seller) =>
                                _buildSellerDropdownItemWithAdvanceAlert(seller))
                            .toList(),
                        onChanged: (v) =>
                            setDialogState(() => selectedSeller = v),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancelar',
                            style: TextStyle(color: Colors.white54))),
                    LedButton(
                      onPressed: selectedSeller == null
                          ? null
                          : () async {
                              final sellerId = selectedSeller!;
                              final clientIds = (rota['books'] as List)
                                  .map((book) =>
                                      book['rawClientData']?['id'] ??
                                      book['id'])
                                  .whereType<String>()
                                  .toList();
                              try {
                                await ApiService()
                                    .batchAssignSeller(clientIds, sellerId);
                                if (!context.mounted) return;
                                Navigator.pop(context);
                                await _loadClients();
                                if (mounted)
                                  ScaffoldMessenger.of(this.context)
                                      .showSnackBar(SnackBar(
                                          content: Text(
                                              'Rota atribuída para ${_sellerName(sellerId)}!'),
                                          backgroundColor: Colors.green));
                              } catch (e) {
                                if (context.mounted)
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content:
                                              Text('Erro ao atribuir rota: $e'),
                                          backgroundColor: Colors.red));
                              }
                            },
                      style: LedButton.styleFrom(
                          backgroundColor: Colors.greenAccent),
                      child: const Text('Atribuir',
                          style: TextStyle(color: Colors.white)),
                    )
                  ],
                )));
  }

  void _atribuirBookDialog(
      Map<String, dynamic> book, String? rotaId, bool isRebolo) {
    String? selectedSeller;
    bool isSubmitting = false;
    showDialog(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (dialogCtx, setDialogState) => AlertDialog(
                  backgroundColor: const Color(0xFF1E1E2C),
                  title: const Text('Atribuir Book Individual',
                      style: TextStyle(color: Colors.white)),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Ficha: ${book['ficha']} (${book['cliente']})',
                          style: const TextStyle(color: Colors.white70)),
                      const SizedBox(height: 16),
                      DropdownButton<String>(
                        value: selectedSeller,
                        isExpanded: true,
                        dropdownColor: const Color(0xFF1E1E2C),
                        hint: const Text('Selecione o Vendedor',
                            style: TextStyle(color: Colors.white54)),
                        items: _companySellers
                            .map((seller) =>
                                _buildSellerDropdownItemWithAdvanceAlert(seller))
                            .toList(),
                        onChanged: isSubmitting
                            ? null
                            : (v) =>
                                setDialogState(() => selectedSeller = v),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                        onPressed: isSubmitting ? null : () => Navigator.pop(dialogCtx),
                        child: const Text('Cancelar',
                            style: TextStyle(color: Colors.white54))),
                    LedButton(
                      onPressed: (selectedSeller == null || isSubmitting)
                          ? null
                          : () async {
                              setDialogState(() => isSubmitting = true);
                              final sellerId = selectedSeller!;
                              final clientId =
                                  (book['rawClientData']?['id'] ?? book['id'])
                                      ?.toString();
                              if (clientId == null || clientId.isEmpty) {
                                setDialogState(() => isSubmitting = false);
                                return;
                              }
                              try {
                                await ApiService()
                                    .batchAssignSeller([clientId], sellerId);
                                if (!dialogCtx.mounted) return;
                                Navigator.pop(dialogCtx, true);

                                // Remover da lista local imediatamente
                                setState(() {
                                  if (rotaId != null) {
                                    final rotas = isRebolo ? _rotasRebolo : _rotasManuais;
                                    final idx = rotas.indexWhere((r) => r['id'] == rotaId);
                                    if (idx != -1 && rotas[idx]['books'] is List) {
                                      (rotas[idx]['books'] as List).removeWhere(
                                          (b) => (b['id'] == clientId || b['ficha'] == book['ficha']));
                                    }
                                  } else {
                                    (isRebolo ? _rebolosNaoAtribuidos : _booksNaoAtribuidos)
                                        .removeWhere((b) => (b['id'] == clientId || b['ficha'] == book['ficha']));
                                  }
                                });

                                await _loadClients();
                                if (mounted) {
                                  ScaffoldMessenger.of(this.context)
                                      .showSnackBar(SnackBar(
                                          content: Text(
                                              '${isRebolo ? "Rebolo" : "Book"} atribuído para ${_sellerName(sellerId)}!'),
                                          backgroundColor: Colors.green));
                                }
                              } catch (e) {
                                if (dialogCtx.mounted) {
                                  setDialogState(() => isSubmitting = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text('Erro ao atribuir: $e'),
                                          backgroundColor: Colors.red));
                                }
                              }
                            },
                      style: LedButton.styleFrom(
                          backgroundColor: Colors.greenAccent),
                      child: isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  color: Colors.black, strokeWidth: 2))
                          : const Text('Atribuir',
                              style: TextStyle(color: Colors.white)),
                    )
                  ],
                )));
  }

  void _moverBook(Map<String, dynamic> book, String? fromRotaId,
      String? toRotaId, bool isRebolo) {
    setState(() {
      // Remover de onde estava
      if (fromRotaId == null) {
        _booksNaoAtribuidos.removeWhere((b) => b['id'] == book['id']);
      } else {
        final rota = _rotasManuais.firstWhere((r) => r['id'] == fromRotaId);
        (rota['books'] as List).removeWhere((b) => b['id'] == book['id']);
      }

      // Adicionar para onde vai
      if (toRotaId == null) {
        _booksNaoAtribuidos.add(book);
      } else {
        final rota = _rotasManuais.firstWhere((r) => r['id'] == toRotaId);
        (rota['books'] as List).add(book);
      }
    });
  }
}

// ── Bottom Sheet de Fichas por Cidade ─────────────────────────────────────────
class _StockBottomSheet extends StatelessWidget {
  final String city;
  final List fichas;
  final VoidCallback? onDistribute;

  const _StockBottomSheet({
    required this.city,
    required this.fichas,
    this.onDistribute,
  });

  Color _reasonColor(String reason) {
    switch (reason) {
      case 'Sem interesse':
        return const Color(0xFFEF5350);
      case 'Sem condições':
        return const Color(0xFFFFA726);
      case 'Book trocado':
        return const Color(0xFF7E57C2);
      case 'Dados incorretos':
        return const Color(0xFF29B6F6);
      case 'Sem qualidade':
        return const Color(0xFF66BB6A);
      default:
        return const Color(0xFF90CAF9);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      decoration: const BoxDecoration(
        color: Color(0xFF12122A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle
          Container(
            margin: const EdgeInsets.only(top: 12),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Row(
              children: [
                const Icon(Icons.location_city_rounded,
                    color: Color(0xFFEF9A9A), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(city,
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      Text('${fichas.length} fichas não-vendidas',
                          style: const TextStyle(
                              color: Color(0xFF90CAF9), fontSize: 12)),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon:
                      const Icon(Icons.close_rounded, color: Color(0xFF90CAF9)),
                ),
              ],
            ),
          ),
          if (onDistribute != null && fichas.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: SizedBox(
                width: double.infinity,
                child: LedButton.icon(
                  onPressed: onDistribute,
                  icon: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
                  label: Text('Distribuir Lote (${fichas.length} Fichas)',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: LedButton.styleFrom(backgroundColor: const Color(0xFFCE93D8)),
                ),
              ),
            ),
          ],
          const Divider(color: Color(0xFF2A2A4A), height: 1),
          // Lista de fichas
          Flexible(
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: fichas.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final f = fichas[i] is Map ? fichas[i] as Map : {};
                final clientName = (f['client'] ?? f['cliente'] ?? f['name'] ?? 'Cliente').toString();
                final seq = (f['seq'] ?? f['ficha'] ?? f['sequenceNumber'] ?? '-').toString();
                final lote = (f['lote'] ?? f['batchId'] ?? 'Rebolo').toString();
                final reason = (f['reason'] ?? f['nonSaleReason'] ?? f['bookStatus'] ?? 'Não-venda').toString();
                final rColor = _reasonColor(reason);

                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A2E),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: rColor.withOpacity(0.2)),
                  ),
                  child: Row(
                    children: [
                      // Número sequencial
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: rColor.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text('${i + 1}',
                              style: TextStyle(
                                  color: rColor,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Nome + ficha
                            Row(children: [
                              Expanded(
                                child: Text(clientName,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13)),
                              ),
                            ]),
                            const SizedBox(height: 4),
                            Row(children: [
                              // Nº da ficha
                              const Icon(Icons.tag_rounded,
                                  color: Color(0xFF4FC3F7), size: 12),
                              const SizedBox(width: 3),
                              Text(seq,
                                  style: const TextStyle(
                                      color: Color(0xFF4FC3F7),
                                      fontSize: 11,
                                      fontFamily: 'monospace')),
                              const SizedBox(width: 12),
                              // Lote
                              const Icon(Icons.inventory_rounded,
                                  color: Color(0xFF90CAF9), size: 12),
                              const SizedBox(width: 3),
                              Text(lote,
                                  style: const TextStyle(
                                      color: Color(0xFF90CAF9), fontSize: 11)),
                            ]),
                          ],
                        ),
                      ),
                      // Motivo
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: rColor.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: rColor.withOpacity(0.35)),
                        ),
                        child: Text(
                          reason.split(' ').take(2).join('\n'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: rColor,
                              fontSize: 9,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ReboloLegendChip extends StatelessWidget {
  final Color color;
  final String label;

  const _ReboloLegendChip({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
                color: color, fontSize: 10, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
