import 'dart:io';
import 'dart:convert';
import '../utils/ui_helpers.dart';
import '../utils/whatsapp_launcher.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:intl/intl.dart';
import 'package:currency_text_input_formatter/currency_text_input_formatter.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import '../servicos/servico_api.dart';
import '../servicos/servico_sincronizacao.dart';
import '../servicos/servico_midia.dart';
import 'tela_sincronizacao.dart' as tela_sincronizacao;
import '../widgets/authenticated_image.dart';
import '../widgets/signature_collector_field.dart';
import '../widgets/led_button.dart';
import '../widgets/admin_ficha_actions.dart';
import '../widgets/admin_sale_adjustment_modal.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';

class SellerClientDetailScreen extends StatefulWidget {
  final Map<String, dynamic> clientData;
  final bool isFotografo;
  final bool isAdmin;
  const SellerClientDetailScreen({
    super.key,
    required this.clientData,
    this.isFotografo = false,
    this.isAdmin = false,
  });

  @override
  // ignore: library_private_types_in_public_api
  State<SellerClientDetailScreen> createState() =>
      _SellerClientDetailScreenState();
}

class _SellerClientDetailScreenState extends State<SellerClientDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isDetailsCollapsed = false;
  late final List<String> _activeTabKeys;
  late final List<Tab> _tabs;

  @override
  void initState() {
    super.initState();
    final features = CompanyFeaturesProvider.instance.current;
    _activeTabKeys = [
      'SALE',
      if (features.naoVenda) 'NON_SALE',
      if (features.agendaLembretes) 'SCHEDULE',
      'PHOTOS',
    ];
    _tabs = [
      const Tab(icon: Icon(Icons.attach_money_rounded), text: 'Venda'),
      if (features.naoVenda)
        const Tab(icon: Icon(Icons.cancel_rounded), text: 'Não Venda'),
      if (features.agendaLembretes)
        const Tab(icon: Icon(Icons.calendar_month_rounded), text: 'Agendar'),
      const Tab(icon: Icon(Icons.camera_alt_rounded), text: 'books'),
    ];
    _tabController = TabController(length: _tabs.length, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging && !_isDetailsCollapsed) {
        setState(() => _isDetailsCollapsed = true);
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _showSuccess(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(children: [
          const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(msg)),
        ]),
        backgroundColor: const Color(0xFF43A047),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.clientData;
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = keyboardHeight > 100;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: const Color(0xFF0F1923),
      body: Column(
        children: [
          // Quando teclado está aberto, exibe barra compacta em vez do cabeçalho completo
          if (isKeyboardOpen)
            _buildCompactHeader(client)
          else
            _buildHeader(client),
          if (!isKeyboardOpen && !widget.isFotografo) _buildClientInfo(client),
          if (!isKeyboardOpen && widget.isFotografo)
            Expanded(
              child: SingleChildScrollView(
                child: _buildClientInfo(client),
              ),
            ),
          if (!widget.isFotografo) _buildTabBar(),
          if (!widget.isFotografo) Expanded(child: _buildTabView(client)),
        ],
      ),
    );
  }

  /// Barra compacta exibida quando o teclado está aberto
  Widget _buildCompactHeader(Map<String, dynamic> client) {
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
          padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_rounded,
                    color: Color(0xFF4FC3F7)),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      client['name'] ?? 'Cliente',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (client['visibleCode'] != null || client['sequenceNumber'] != null)
                      Text(
                        (client['visibleCode'] ?? client['sequenceNumber']).toString(),
                        style: const TextStyle(
                            color: Color(0xFF4FC3F7),
                            fontSize: 11,
                            fontFamily: 'monospace'),
                      ),
                  ],
                ),
              ),
              if (widget.isAdmin)
                AdminUniversalFichaMenu(
                  client: client,
                  iconColor: const Color(0xFF4FC3F7),
                  onActionDone: () {
                    if (mounted) Navigator.pop(context, true);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(Map<String, dynamic> client) {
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
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 12),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_rounded,
                    color: Color(0xFF4FC3F7)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      client['name'] ?? 'Cliente',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold),
                    ),
                    Text(
                      (client['visibleCode'] ?? client['sequenceNumber'] ?? '').toString(),
                      style: const TextStyle(
                          color: Color(0xFF4FC3F7),
                          fontSize: 12,
                          fontFamily: 'monospace'),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () {
                  Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              const tela_sincronizacao.SyncScreen()));
                },
                icon: Consumer<SyncService>(builder: (context, sync, child) {
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      const Icon(Icons.cloud_sync, color: Color(0xFF4FC3F7)),
                      if (sync.pendingRequests.isNotEmpty)
                        Positioned(
                          right: 0,
                          top: 0,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            constraints: const BoxConstraints(
                                minWidth: 12, minHeight: 12),
                            child: Text(
                              '${sync.pendingRequests.length}',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 8),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                    ],
                  );
                }),
                tooltip: 'Envios Pendentes',
              ),
              if (widget.isAdmin)
                AdminUniversalFichaMenu(
                  client: client,
                  iconColor: const Color(0xFF4FC3F7),
                  onActionDone: () {
                    if (mounted) Navigator.pop(context, true);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildClientInfo(Map<String, dynamic> client) {
    Color? parseColor(dynamic colorValue) {
      if (colorValue == null) return null;
      String colorStr = colorValue.toString().trim();
      if (colorStr.isEmpty || colorStr == 'NO_GATE') return null;
      if (colorStr.contains(';')) {
        colorStr = colorStr.split(';')[0].trim();
      }
      if (colorStr.isEmpty) return null;
      if (colorStr.startsWith('Color(')) {
        final val = colorStr.split('(0x')[1].split(')')[0];
        return Color(int.parse(val, radix: 16));
      }
      final intVal = int.tryParse(colorStr);
      if (intVal != null) return Color(intVal);
      return null;
    }

    Color? parsedHouseColor = parseColor(client['houseColor']);
    Color? parsedGateColor = parseColor(client['gateColor']);

    String? houseFinish = client['houseFinish']?.toString();
    if (houseFinish == null || houseFinish.isEmpty) {
      final rawHouseColor = client['houseColor']?.toString() ?? '';
      if (rawHouseColor.contains('NO_REBOCO')) {
        houseFinish = 'NO_REBOCO';
      } else if (rawHouseColor.contains('SEM_REBOCO')) {
        houseFinish = 'SEM_REBOCO';
      }
    }

    final bool hasNoGate = client['hasNoGate'] == true ||
        client['hasGate'] == false ||
        client['gateColor']?.toString() == 'NO_GATE';

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: _isDetailsCollapsed ? 8 : 12,
      ),
      decoration:
          UIHelpers.getLedDecoration(client['bookStatus']?.toString()).copyWith(
        border:
            Border(bottom: BorderSide(color: Colors.white.withOpacity(0.08))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Resumo sempre visível com dados essenciais e botão de recolher / expandir (>= 48px target)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Telefone Principal com WhatsApp
                    if (client['phone1'] != null &&
                        client['phone1'].toString().isNotEmpty)
                      GestureDetector(
                        onTap: () async {
                          await WhatsAppLauncher.open(
                            context: context,
                            phone: client['phone1']?.toString(),
                          );
                        },
                        child: Container(
                          color: Colors.transparent,
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _infoRow(FontAwesomeIcons.whatsapp,
                              client['phone1'].toString()),
                        ),
                      ),
                    // Telefone Secundário com WhatsApp (quando existir)
                    if (client['phone2'] != null &&
                        client['phone2'].toString().isNotEmpty)
                      GestureDetector(
                        onTap: () async {
                          await WhatsAppLauncher.open(
                            context: context,
                            phone: client['phone2']?.toString(),
                          );
                        },
                        child: Container(
                          color: Colors.transparent,
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _infoRow(FontAwesomeIcons.whatsapp,
                              client['phone2'].toString()),
                        ),
                      ),
                    // Endereço com Google Maps
                    GestureDetector(
                      onTap: () async {
                        final street = client['street']?.toString() ?? '';
                        final number = client['number']?.toString() ?? '';
                        final neighborhood =
                            client['neighborhood']?.toString() ?? '';
                        final city = client['city']?.toString() ?? '';
                        final state = client['state']?.toString() ?? '';
                        final parts = [
                          if (street.isNotEmpty) street,
                          if (number.isNotEmpty) number,
                          if (neighborhood.isNotEmpty) neighborhood,
                          if (city.isNotEmpty) city,
                          if (state.isNotEmpty) state,
                          'Brasil',
                        ];
                        final q = parts.join(', ');
                        final url = Uri.parse(
                            'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(q)}');
                        if (await canLaunchUrl(url)) {
                          await launchUrl(url,
                              mode: LaunchMode.externalApplication);
                        }
                      },
                      child: Container(
                        color: Colors.transparent,
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Builder(builder: (context) {
                          final condoParts = [
                            if (client['condo'] != null &&
                                client['condo'].toString().isNotEmpty)
                              client['condo'].toString(),
                            if (client['block'] != null &&
                                client['block'].toString().isNotEmpty)
                              'Bl ${client['block']}',
                            if (client['apartment'] != null &&
                                client['apartment'].toString().isNotEmpty)
                              'Ap ${client['apartment']}',
                            if (client['complement'] != null &&
                                client['complement'].toString().isNotEmpty)
                              client['complement'].toString(),
                          ];
                          final condoStr = condoParts.isNotEmpty
                              ? ' (${condoParts.join(', ')})'
                              : '';
                          return _infoRow(Icons.location_on_rounded,
                              "${client['street'] ?? ''}, ${client['number'] ?? ''}$condoStr — ${client['city'] ?? ''}");
                        }),
                      ),
                    ),
                    // Ponto de Referência (quando existir)
                    if (client['referencePoint'] != null &&
                        client['referencePoint'].toString().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: _infoRow(
                            Icons.place, "Ref: ${client['referencePoint']}"),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // Botão para alternar recolhimento com área de toque mínima de 48px
              InkWell(
                key: const ValueKey('toggle_client_details_button'),
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  setState(() => _isDetailsCollapsed = !_isDetailsCollapsed);
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _isDetailsCollapsed ? 'Ver detalhes' : 'Ocultar',
                        style: const TextStyle(
                          color: Color(0xFF4FC3F7),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _isDetailsCollapsed
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_up_rounded,
                        color: const Color(0xFF4FC3F7),
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Detalhes estendidos recolhíveis com animação suave
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: _isDetailsCollapsed
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (parsedHouseColor != null ||
                            houseFinish != null ||
                            hasNoGate ||
                            parsedGateColor != null ||
                            client['visitTime'] != null ||
                            client['profession'] != null ||
                            (client['children'] != null &&
                                client['children'] is List &&
                                (client['children'] as List).isNotEmpty)) ...[
                          const SizedBox(height: 6),
                          const Divider(color: Colors.white12),
                          if (parsedHouseColor != null ||
                              houseFinish != null ||
                              hasNoGate ||
                              parsedGateColor != null) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 16,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.start,
                              children: [
                                if (parsedHouseColor != null || houseFinish != null)
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      const Text('Casa',
                                          style: TextStyle(
                                              color: Colors.white54,
                                              fontSize: 10)),
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (parsedHouseColor != null)
                                            Container(
                                              width: 22,
                                              height: 22,
                                              margin: const EdgeInsets.only(right: 6),
                                              decoration: BoxDecoration(
                                                color: parsedHouseColor,
                                                shape: BoxShape.circle,
                                                border:
                                                    Border.all(color: Colors.white30),
                                              ),
                                            ),
                                          if (houseFinish != null)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFCE93D8).withOpacity(0.2),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(
                                                    color: const Color(0xFFCE93D8).withOpacity(0.5)),
                                              ),
                                              child: Text(
                                                houseFinish == 'NO_REBOCO'
                                                    ? 'No reboco'
                                                    : 'Sem reboco',
                                                style: const TextStyle(
                                                    color: Color(0xFFCE93D8),
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                        ],
                                      )
                                    ],
                                  ),
                                if (hasNoGate)
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      const Text('Portão',
                                          style: TextStyle(
                                              color: Colors.white54,
                                              fontSize: 10)),
                                      const SizedBox(height: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: Colors.orange.withOpacity(0.15),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                              color: Colors.orange.withOpacity(0.4)),
                                        ),
                                        child: const Text(
                                          'Sem portão',
                                          style: TextStyle(
                                              color: Colors.orangeAccent,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ],
                                  )
                                else if (parsedGateColor != null)
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.center,
                                    children: [
                                      const Text('Cor do Portão',
                                          style: TextStyle(
                                              color: Colors.white54,
                                              fontSize: 10)),
                                      const SizedBox(height: 4),
                                      Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: parsedGateColor,
                                          shape: BoxShape.circle,
                                          border:
                                              Border.all(color: Colors.white30),
                                        ),
                                      )
                                    ],
                                  ),
                              ],
                            ),
                          ],
                          if (client['profession'] != null &&
                              client['profession'].toString().isNotEmpty) ...[
                            const SizedBox(height: 6),
                            _infoRow(
                                Icons.work, client['profession'].toString()),
                          ],
                          if (client['visitTime'] != null) ...[
                            const SizedBox(height: 4),
                            _infoRow(Icons.access_time,
                                "Visita: ${client['visitTime']}"),
                          ],
                          if (client['children'] != null &&
                              client['children'] is List &&
                              (client['children'] as List).isNotEmpty) ...[
                            const SizedBox(height: 6),
                            _infoRow(
                              Icons.child_care,
                              (client['children'] as List).length == 1
                                  ? "Criança: ${UIHelpers.formatChildren(client['children'])}"
                                  : "Crianças: ${UIHelpers.formatChildren(client['children'])}",
                            ),
                          ],
                        ],
                        if (client['signatureUrl'] != null &&
                            client['signatureUrl']
                                .toString()
                                .trim()
                                .isNotEmpty) ...[
                          const SizedBox(height: 8),
                          const Divider(color: Colors.white12),
                          const SizedBox(height: 6),
                          const Text('Assinatura do Cliente (Ficha)',
                              style: TextStyle(
                                  color: Colors.white54, fontSize: 10)),
                          const SizedBox(height: 4),
                          Container(
                            height: 70,
                            width: double.infinity,
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: AuthenticatedImage(
                              url: client['signatureUrl'].toString(),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ],
                        if (!widget.isFotografo &&
                            client['nonSales'] != null &&
                            client['nonSales'] is List &&
                            (client['nonSales'] as List).isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.red.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: Colors.redAccent.withOpacity(0.4)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: const [
                                    Icon(Icons.report_problem_rounded,
                                        color: Colors.redAccent, size: 16),
                                    SizedBox(width: 8),
                                    Text('Histórico de Não-Venda (Rebolo)',
                                        style: TextStyle(
                                            color: Colors.redAccent,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12)),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                ...(client['nonSales'] as List).map((ns) {
                                  final reason = ns['reason'] ??
                                      'Motivo não especificado';
                                  final sellerName = ns['seller']?['name'] ??
                                      ns['sellerName'] ??
                                      'Vendedor';
                                  final dateStr = ns['date'] != null
                                      ? ns['date'].toString().split('T')[0]
                                      : '';
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                        '• Motivo: "$reason" | Vendedor: $sellerName ($dateStr)',
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500)),
                                  );
                                }).toList(),
                              ],
                            ),
                          ),
                        ],
                        if (client['appointments'] != null &&
                            client['appointments'] is List &&
                            (client['appointments'] as List).isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Builder(builder: (context) {
                            final appts = List<Map<String, dynamic>>.from(
                              (client['appointments'] as List)
                                  .whereType<Map>()
                                  .map((e) => Map<String, dynamic>.from(e)),
                            );
                            if (appts.isEmpty) return const SizedBox.shrink();
                            appts.sort((a, b) => (b['date'] ?? '')
                                .toString()
                                .compareTo((a['date'] ?? '').toString()));
                            final latest = appts.first;
                            final dtStr = _formatFichaAppointmentDateTime(latest);
                            final obs = (latest['observation'] ?? '').toString().trim();
                            return Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF).withOpacity(0.1),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: const Color(0xFF00E5FF).withOpacity(0.45)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.event_available_rounded,
                                      color: Color(0xFF00E5FF), size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Agendamento Ativo',
                                          style: TextStyle(
                                            color: Color(0xFF00E5FF),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 12,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          dtStr,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (obs.isNotEmpty)
                                          Text(
                                            obs,
                                            style: const TextStyle(
                                                color: Colors.white70, fontSize: 11),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                        if (client['cityClosedAt'] != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.amber.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color: Colors.amberAccent.withOpacity(0.6)),
                            ),
                            child: Row(
                              children: const [
                                Icon(Icons.lock_rounded,
                                    color: Colors.amberAccent, size: 18),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Cidade Encerrada: Bloqueado para novas vendas e não-vendas.',
                                    style: TextStyle(
                                        color: Colors.amberAccent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String text) {
    return Row(children: [
      Icon(icon, color: const Color(0xFF4FC3F7), size: 14),
      const SizedBox(width: 6),
      Expanded(
          child: Text(text,
              style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 12),
              overflow: TextOverflow.ellipsis)),
    ]);
  }

  Widget _buildTabBar() {
    return Container(
      color: const Color(0xFF1A2535),
      child: TabBar(
        controller: _tabController,
        onTap: (index) {
          if (!_isDetailsCollapsed) {
            setState(() => _isDetailsCollapsed = true);
          }
        },
        tabs: _tabs,
        labelColor: const Color(0xFF4FC3F7),
        unselectedLabelColor: const Color(0xFF546E7A),
        labelStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
        indicatorColor: const Color(0xFF4FC3F7),
        indicatorWeight: 2,
        dividerColor: Colors.transparent,
      ),
    );
  }

  Widget _buildTabView(Map<String, dynamic> client) {
    return TabBarView(
      physics: const NeverScrollableScrollPhysics(),
      controller: _tabController,
      children: _activeTabKeys.map((key) {
        switch (key) {
          case 'NON_SALE':
            return _NonSaleTab(client: client, onSuccess: _showSuccess);
          case 'SCHEDULE':
            return _ScheduleTab(client: client, onSuccess: _showSuccess);
          case 'PHOTOS':
            return _PhotosTab(clientId: client['id'], onSuccess: _showSuccess);
          case 'SALE':
          default:
            return _SaleTab(
              client: client,
              isAdmin: widget.isAdmin,
              onSuccess: _showSuccess,
            );
        }
      }).toList(),
    );
  }
}

// ── Shared style helpers ──────────────────────────────────────────────────────
InputDecoration _fieldDecoration(String label, IconData icon) {
  return InputDecoration(
    labelText: label,
    labelStyle: const TextStyle(color: Color(0xFF90CAF9)),
    prefixIcon: Icon(icon, color: const Color(0xFF4FC3F7), size: 18),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: Colors.white.withOpacity(0.15), width: 1),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF4FC3F7), width: 1.5),
    ),
    filled: true,
    fillColor: Colors.white.withOpacity(0.05),
  );
}

String _formatFichaAppointmentDateTime(Map<String, dynamic> appt) {
  final rawDate = (appt['date'] ?? appt['dateTime'] ?? '').toString();
  final rawTime = (appt['time'] ?? appt['brTime'] ?? '').toString().trim();
  String ymdDisplay = '';
  if (rawDate.isNotEmpty) {
    final parsed = DateTime.tryParse(rawDate);
    if (parsed != null) {
      final base = rawDate.endsWith('T00:00:00.000Z')
          ? DateTime(parsed.year, parsed.month, parsed.day)
          : parsed.toUtc().subtract(const Duration(hours: 3));
      ymdDisplay = DateFormat('dd/MM/yyyy').format(base);
    } else if (rawDate.length >= 10) {
      ymdDisplay = rawDate.substring(0, 10);
    }
  }
  if (rawTime.isNotEmpty) {
    return ymdDisplay.isNotEmpty ? '$ymdDisplay às $rawTime' : rawTime;
  }
  return ymdDisplay.isNotEmpty ? ymdDisplay : 'Horário agendado';
}

Widget _confirmButton(
    {required bool isLoading,
    required VoidCallback? onPressed,
    required String label,
    required List<Color> colors}) {
  return Container(
    height: 50,
    decoration: BoxDecoration(
      gradient: LinearGradient(colors: colors),
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
            color: colors.last.withOpacity(0.35),
            blurRadius: 12,
            offset: const Offset(0, 5)),
      ],
    ),
    child: LedButton(
      onPressed: isLoading ? null : onPressed,
      style: LedButton.styleFrom(
        backgroundColor: Colors.transparent,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: isLoading
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                  color: Colors.white, strokeWidth: 2))
          : Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  letterSpacing: 0.8)),
    ),
  );
}

class _SaleTab extends StatefulWidget {
  final Map<String, dynamic> client;
  final bool isAdmin;
  final void Function(String) onSuccess;
  const _SaleTab({
    required this.client,
    this.isAdmin = false,
    required this.onSuccess,
  });

  @override
  State<_SaleTab> createState() => _SaleTabState();
}

class _SaleTabState extends State<_SaleTab> {
  final _valorVendaController = TextEditingController();
  final _observacoesController = TextEditingController();
  bool _isLoading = false;

  // Crediário / Parcelado
  bool _isCrediario = false;
  int _installmentsCount = 4;
  String _installmentCalculationMode = 'BY_COUNT'; // 'BY_COUNT' or 'BY_AMOUNT'
  final _desiredInstallmentAmountController = TextEditingController();
  String _periodicity = 'MONTHLY';
  DateTime _firstDueDate = DateTime.now().add(const Duration(days: 30));

  late final TextEditingController _buyerNameController;
  late final TextEditingController _buyerCpfController;
  late final TextEditingController _cepController;
  late final TextEditingController _streetController;
  late final TextEditingController _numberController;
  late final TextEditingController _neighborhoodController;
  late final TextEditingController _cityController;
  late final TextEditingController _stateController;
  late final TextEditingController _complementController;

  Uint8List? _collectedBuyerSignatureBytes;

  // Formas de pagamento divididas (Dinheiro, Pix, Cartão Crédito, Cartão Débito)
  final Map<String, bool> _selectedPaymentMethods = {
    'CASH': true,
    'PIX': false,
    'CREDIT': false,
    'DEBIT': false,
  };
  final Map<String, TextEditingController> _paymentAmountControllers = {
    'CASH': TextEditingController(),
    'PIX': TextEditingController(),
    'CREDIT': TextEditingController(),
    'DEBIT': TextEditingController(),
  };

  static const List<String> _productOptions = ['Book', 'Capa', 'Mídia', 'Defeito'];
  final Set<String> _selectedProducts = {'Book', 'Capa', 'Mídia'};
  int _bookQuantity = 1;

  List<String> get _visibleProductOptions =>
      CompanyFeaturesProvider.instance.current.estoqueCapas
          ? _productOptions
          : _productOptions.where((p) => p != 'Capa').toList();

  bool get _hasCover =>
      CompanyFeaturesProvider.instance.current.estoqueCapas &&
      _selectedProducts.contains('Capa');
  String get _product =>
      _visibleProductOptions.where(_selectedProducts.contains).join(' + ');

  File? _receiptPhoto;

  @override
  void initState() {
    super.initState();
    final features = CompanyFeaturesProvider.instance.current;
    if (!features.estoqueCapas) {
      _selectedProducts.remove('Capa');
    }
    // Seleciona automaticamente a primeira forma de pagamento habilitada para a empresa
    String? firstEnabled;
    for (final k in _selectedPaymentMethods.keys) {
      final enabled = features.isPaymentMethodEnabled(k);
      _selectedPaymentMethods[k] = false;
      if (enabled && firstEnabled == null) {
        firstEnabled = k;
      }
    }
    if (firstEnabled != null) {
      _selectedPaymentMethods[firstEnabled] = true;
    }
    final client = widget.client;
    _buyerNameController = TextEditingController(
        text: client['name']?.toString() ?? client['mainContact']?.toString() ?? '');
    _buyerCpfController = TextEditingController(text: client['cpf']?.toString() ?? '');
    _cepController = TextEditingController(
        text: client['cep']?.toString() ?? client['postalCode']?.toString() ?? '');
    _streetController = TextEditingController(text: client['street']?.toString() ?? '');
    _numberController = TextEditingController(text: client['number']?.toString() ?? '');
    _neighborhoodController =
        TextEditingController(text: client['neighborhood']?.toString() ?? '');
    _cityController = TextEditingController(text: client['city']?.toString() ?? '');
    _stateController = TextEditingController(text: client['state']?.toString() ?? 'PR');
    _complementController =
        TextEditingController(text: client['complement']?.toString() ?? '');
  }

  @override
  void dispose() {
    _valorVendaController.dispose();
    _observacoesController.dispose();
    _buyerNameController.dispose();
    _buyerCpfController.dispose();
    _cepController.dispose();
    _streetController.dispose();
    _numberController.dispose();
    _neighborhoodController.dispose();
    _cityController.dispose();
    _stateController.dispose();
    _complementController.dispose();
    _desiredInstallmentAmountController.dispose();
    for (final ctrl in _paymentAmountControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  bool _validateCpf(String cpf) {
    final clean = cpf.replaceAll(RegExp(r'\D'), '');
    if (clean.length != 11) return false;
    if (RegExp(r'^(\d)\1{10}$').hasMatch(clean)) return false;

    int sum1 = 0;
    for (int i = 0; i < 9; i++) {
      sum1 += int.parse(clean[i]) * (10 - i);
    }
    int rest1 = (sum1 * 10) % 11;
    if (rest1 == 10) rest1 = 0;
    if (rest1 != int.parse(clean[9])) return false;

    int sum2 = 0;
    for (int i = 0; i < 10; i++) {
      sum2 += int.parse(clean[i]) * (11 - i);
    }
    int rest2 = (sum2 * 10) % 11;
    if (rest2 == 10) rest2 = 0;
    if (rest2 != int.parse(clean[10])) return false;

    return true;
  }

  List<Map<String, dynamic>> _calculateSchedule({
    required int financedCents,
    required String calculationMode,
    required int installmentsCount,
    required int desiredInstallmentAmountCents,
    required String periodicity,
    required DateTime firstDate,
  }) {
    if (financedCents <= 0) return [];

    final List<Map<String, dynamic>> schedule = [];

    DateTime calculateDueDate(int i) {
      if (periodicity == 'BIWEEKLY') {
        return firstDate.add(Duration(days: i * 15)); // Regra quinzenal a cada 15 dias
      } else {
        return DateTime(firstDate.year, firstDate.month + i, firstDate.day);
      }
    }

    if (calculationMode == 'BY_AMOUNT' && desiredInstallmentAmountCents > 0) {
      int remaining = financedCents;
      int i = 0;
      while (remaining > 0 && i < 48) {
        final amountCents = remaining >= desiredInstallmentAmountCents
            ? desiredInstallmentAmountCents
            : remaining;
        remaining -= amountCents;
        schedule.add({
          'number': i + 1,
          'dueDate': calculateDueDate(i),
          'amountCents': amountCents,
          'amount': amountCents / 100.0,
        });
        i++;
      }
    } else {
      final count = installmentsCount.clamp(1, 48);
      final baseAmount = financedCents ~/ count;
      final remainder = financedCents % count;

      for (int i = 0; i < count; i++) {
        final amountCents = (i == count - 1) ? (baseAmount + remainder) : baseAmount;
        schedule.add({
          'number': i + 1,
          'dueDate': calculateDueDate(i),
          'amountCents': amountCents,
          'amount': amountCents / 100.0,
        });
      }
    }

    return schedule;
  }

  int _parseCents(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return 0;
    if (clean.contains(',')) {
      final withoutThousandDots = clean.replaceAll('.', '');
      final parts = withoutThousandDots.split(',');
      final reais = int.tryParse(parts[0].replaceAll(RegExp(r'\D'), '')) ?? 0;
      int centavos = 0;
      if (parts.length > 1) {
        final centStr = parts[1].replaceAll(RegExp(r'\D'), '');
        if (centStr.length == 1) {
          centavos = (int.tryParse(centStr) ?? 0) * 10;
        } else if (centStr.length >= 2) {
          centavos = int.tryParse(centStr.substring(0, 2)) ?? 0;
        }
      }
      return (reais * 100) + centavos;
    }
    if (clean.contains('.')) {
      final parts = clean.split('.');
      if (parts.length == 2 && parts[1].length <= 2) {
        final reais = int.tryParse(parts[0].replaceAll(RegExp(r'\D'), '')) ?? 0;
        final centStr = parts[1].replaceAll(RegExp(r'\D'), '');
        int centavos = 0;
        if (centStr.length == 1) {
          centavos = (int.tryParse(centStr) ?? 0) * 10;
        } else if (centStr.length >= 2) {
          centavos = int.tryParse(centStr.substring(0, 2)) ?? 0;
        }
        return (reais * 100) + centavos;
      }
    }
    final digits = clean.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return 0;
    final val = int.tryParse(digits) ?? 0;
    return val * 100;
  }

  double _parseMonetary(String text) {
    return _parseCents(text) / 100.0;
  }

  Future<Map<String, String>?> _showMinPriceOverrideDialog({
    required double saleValue,
    required int minUnitCents,
    required int minTotalCents,
  }) async {
    final apiService = Provider.of<ApiService>(context, listen: false);
    final clientId = widget.client['id']?.toString() ?? '';
    final fichaRef = (widget.client['visibleCode'] ??
            widget.client['sequenceNumber'] ??
            clientId)
        .toString();

    // Checar automaticamente se já há aprovação online válida para esta ficha
    try {
      final approvedList = await apiService.getPriceOverrideRequests(
        status: 'APPROVED',
        clientId: clientId,
      );
      final saleCents = (saleValue * 100).round();
      for (final req in approvedList) {
        final reqQty = int.tryParse((req['bookQuantity'] ?? 1).toString()) ?? 1;
        final reqValCents =
            int.tryParse((req['requestedValueCents'] ?? 0).toString()) ?? 0;
        if (reqQty == _bookQuantity && saleCents >= reqValCents) {
          return {
            'priceOverrideRequestId': req['id'].toString(),
            'priceOverrideReason': (req['reason'] ?? 'Aprovação online do Admin').toString(),
          };
        }
      }
    } catch (_) {}

    if (!mounted) return null;

    final pinController = TextEditingController();
    final reasonController = TextEditingController();
    bool requestingOnline = false;
    String? statusFeedback;
    bool statusIsError = false;

    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF111C2D),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: Colors.amber.withOpacity(0.55)),
          ),
          title: const Row(
            children: [
              Icon(Icons.lock_rounded, color: Colors.amberAccent, size: 22),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Valor Abaixo do Mínimo',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.amber.withOpacity(0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ficha: $fichaRef · Quantidade: $_bookQuantity book(s)',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Mínimo exigido: R\$ ${(minTotalCents / 100.0).toStringAsFixed(2)} ($_bookQuantity × R\$ ${(minUnitCents / 100.0).toStringAsFixed(2)})',
                        style: const TextStyle(
                            color: Colors.amberAccent, fontSize: 12),
                      ),
                      Text(
                        'Valor informado: R\$ ${saleValue.toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Para liberar esta venda (inclusive com defeito ou mídia), digite o PIN de 6 dígitos fornecido pelo Admin (funciona offline) ou peça liberação online:',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinController,
                  keyboardType: TextInputType.number,
                  maxLength: 7,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 3,
                  ),
                  decoration: InputDecoration(
                    labelText: 'PIN de Liberação (6 dígitos)',
                    hintText: '000000',
                    counterText: '',
                    labelStyle: const TextStyle(color: Color(0xFF90CAF9)),
                    hintStyle: const TextStyle(color: Colors.white24),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.06),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reasonController,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: 'Motivo do desconto / exceção *',
                    hintText: 'Ex: Book com pequeno defeito na impressão',
                    labelStyle: const TextStyle(color: Color(0xFF90CAF9)),
                    hintStyle: const TextStyle(color: Colors.white30, fontSize: 12),
                    filled: true,
                    fillColor: Colors.white.withOpacity(0.06),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                if (statusFeedback != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (statusIsError ? Colors.redAccent : Colors.green)
                          .withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: statusIsError ? Colors.redAccent : Colors.green,
                      ),
                    ),
                    child: Text(
                      statusFeedback!,
                      style: TextStyle(
                        color: statusIsError
                            ? Colors.redAccent
                            : Colors.greenAccent,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF4FC3F7),
                    side: const BorderSide(color: Color(0xFF4FC3F7)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: requestingOnline
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF4FC3F7),
                          ),
                        )
                      : const Icon(Icons.notifications_active_rounded, size: 18),
                  label: const Text(
                    'Solicitar Liberação Online ao Admin',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  onPressed: requestingOnline
                      ? null
                      : () async {
                          final reason = reasonController.text.trim();
                          if (reason.length < 3) {
                            setDialogState(() {
                              statusFeedback =
                                  'Informe o motivo (mínimo 3 caracteres) para solicitar ao Admin.';
                              statusIsError = true;
                            });
                            return;
                          }
                          setDialogState(() {
                            requestingOnline = true;
                            statusFeedback = null;
                          });
                          try {
                            await apiService.requestPriceOverride(
                              clientId: clientId,
                              bookQuantity: _bookQuantity,
                              requestedValue: saleValue,
                              reason: reason,
                            );
                            setDialogState(() {
                              requestingOnline = false;
                              statusIsError = false;
                              statusFeedback =
                                  'Solicitação enviada! Assim que o Admin aprovar no painel (ou te passar o PIN), toque em Confirmar Venda novamente.';
                            });
                          } catch (e) {
                            setDialogState(() {
                              requestingOnline = false;
                              statusIsError = true;
                              statusFeedback =
                                  'Sem sinal ou erro ao enviar online (${UIHelpers.friendlyError(e)}). Peça o PIN de 6 dígitos por telefone/WhatsApp.';
                            });
                          }
                        },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2E7D32),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.vpn_key_rounded, size: 16),
              label: const Text('Liberar com PIN'),
              onPressed: () {
                final cleanPin =
                    pinController.text.replaceAll(RegExp(r'\D'), '');
                if (cleanPin.length != 6) {
                  setDialogState(() {
                    statusFeedback =
                        'Digite os 6 dígitos do PIN informado pelo Admin.';
                    statusIsError = true;
                  });
                  return;
                }
                Navigator.of(ctx).pop({
                  'priceOverridePin': cleanPin,
                  'priceOverrideReason': reasonController.text.trim().isNotEmpty
                      ? reasonController.text.trim()
                      : 'Liberado com PIN de 6 dígitos do Admin',
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  void _submit() async {
    if (_isLoading) return;
    final features = CompanyFeaturesProvider.instance.current;
    final regime = CompanyFeaturesProvider.instance.regime;
    if (_selectedProducts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(features.estoqueCapas
              ? 'Selecione ao menos um item de Produto (Book, Capa, Mídia ou Defeito).'
              : 'Selecione ao menos um item de Produto (Book, Mídia ou Defeito).'),
          backgroundColor: Colors.red));
      return;
    }
    final double valor = _parseMonetary(_valorVendaController.text);
    if (_valorVendaController.text.isEmpty || valor <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Informe um valor de venda válido.'),
          backgroundColor: Colors.red));
      return;
    }

    final totalCents = (valor * 100).round();
    final List<Map<String, dynamic>> paymentsList = [];
    int sumCents = 0;

    for (final entry in _selectedPaymentMethods.entries) {
      if (entry.value) {
        final ctrl = _paymentAmountControllers[entry.key]!;
        final val = _parseMonetary(ctrl.text);
        if (val <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Informe um valor maior que zero para a forma selecionada (${_getMethodLabel(entry.key)}).'),
              backgroundColor: Colors.red));
          return;
        }
        final pCents = (val * 100).round();
        sumCents += pCents;
        paymentsList.add({
          'method': entry.key,
          'amount': (pCents / 100.0),
        });
      }
    }

    if (paymentsList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Selecione pelo menos uma forma de pagamento.'),
          backgroundColor: Colors.red));
      return;
    }

    Map<String, dynamic>? creditPayload;
    if (_isCrediario) {
      if (sumCents < 15000) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Toda nova venda com crediário exige entrada de pelo menos R\$ 150,00.'),
            backgroundColor: Colors.red));
        return;
      }
      if (sumCents >= totalCents) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('A entrada não pode ser igual ou superior ao valor total. Se o pagamento for total, desative o crediário.'),
            backgroundColor: Colors.red));
        return;
      }
      final buyerName = _buyerNameController.text.trim();
      if (buyerName.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Informe o nome do titular/responsável financeiro.'),
            backgroundColor: Colors.red));
        return;
      }
      final buyerCpf = _buyerCpfController.text.trim();
      if (!_validateCpf(buyerCpf)) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('CPF do titular financeiro inválido ou com dígitos verificadores incorretos.'),
            backgroundColor: Colors.red));
        return;
      }
      final street = _streetController.text.trim();
      final number = _numberController.text.trim();
      final neighborhood = _neighborhoodController.text.trim();
      final city = _cityController.text.trim();
      final state = _stateController.text.trim();
      final cep = _cepController.text.trim();
      if (street.isEmpty || number.isEmpty || neighborhood.isEmpty || city.isEmpty || state.isEmpty || cep.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Informe o endereço completo (CEP, rua, número, bairro, cidade e UF) para o contrato.'),
            backgroundColor: Colors.red));
        return;
      }
      if (_collectedBuyerSignatureBytes == null ||
          _collectedBuyerSignatureBytes!.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('A assinatura digital do comprador no termo de parcelamento é obrigatória.'),
            backgroundColor: Colors.red));
        return;
      }

      final sigBase64 =
          'data:image/png;base64,${base64Encode(_collectedBuyerSignatureBytes!)}';

      final financedCents = totalCents - sumCents;
      final desiredCents = _parseCents(_desiredInstallmentAmountController.text);

      if (_installmentCalculationMode == 'BY_AMOUNT') {
        if (desiredCents <= 0) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Informe um valor desejado por parcela válido maior que zero.'),
            backgroundColor: Colors.red,
          ));
          return;
        }
        final calculatedCount = (financedCents / desiredCents).ceil();
        if (calculatedCount > 24) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
              'O valor desejado de R\$ ${(desiredCents / 100.0).toStringAsFixed(2)} resulta em $calculatedCount parcelas, excedendo o limite de 24 parcelas. Aumente o valor por parcela.',
            ),
            backgroundColor: Colors.red,
          ));
          return;
        }
      }

      final schedule = _calculateSchedule(
        financedCents: financedCents,
        calculationMode: _installmentCalculationMode,
        installmentsCount: _installmentsCount,
        desiredInstallmentAmountCents: desiredCents,
        periodicity: _periodicity,
        firstDate: _firstDueDate,
      );

      creditPayload = {
        'buyerName': buyerName,
        'buyerCpf': buyerCpf.replaceAll(RegExp(r'\D'), ''),
        'buyerPhone': widget.client['phone'] ?? widget.client['phone2'] ?? '',
        'postalCode': cep,
        'street': street,
        'number': number,
        'neighborhood': neighborhood,
        'city': city,
        'state': state,
        'complement': _complementController.text.trim(),
        'installmentsCount': schedule.length,
        'installmentCalculationMode': _installmentCalculationMode,
        'desiredInstallmentAmountCents': _installmentCalculationMode == 'BY_AMOUNT' ? desiredCents : null,
        'installments': schedule.map((s) => {
          'installmentNumber': s['number'],
          'dueDate': (s['dueDate'] as DateTime).toIso8601String(),
          'amountCents': s['amountCents'],
        }).toList(),
        'periodicity': _periodicity,
        'firstDueDate': _firstDueDate.toIso8601String(),
        'signedAgreementUrl': sigBase64,
        'notes': _observacoesController.text.trim(),
      };
    } else {
      if (sumCents != totalCents) {
        final diff = ((sumCents - totalCents) / 100.0);
        final diffStr = diff > 0 ? 'excede em R\$ ${diff.toStringAsFixed(2)}' : 'falta R\$ ${(-diff).toStringAsFixed(2)}';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('A soma das parcelas (R\$ ${(sumCents / 100.0).toStringAsFixed(2)}) não bate com a venda (R\$ ${valor.toStringAsFixed(2)}). Valor $diffStr.'),
            backgroundColor: Colors.red));
        return;
      }
    }

    if (regime.requireSaleReceiptPhoto && _receiptPhoto == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Tire a foto do comprovante antes de confirmar a venda.'),
          backgroundColor: Colors.orange));
      return;
    }

    // Trava de preço mínimo (minBookSalePriceCents × _bookQuantity) para vendedores
    Map<String, String>? overrideData;
    if (!widget.isAdmin &&
        regime.minBookSalePriceEnabled &&
        regime.minBookSalePriceCents != null &&
        regime.minBookSalePriceCents! > 0) {
      final minTotalCents = regime.minBookSalePriceCents! * _bookQuantity;
      if (totalCents < minTotalCents) {
        overrideData = await _showMinPriceOverrideDialog(
          saleValue: valor,
          minUnitCents: regime.minBookSalePriceCents!,
          minTotalCents: minTotalCents,
        );
        if (overrideData == null || !mounted) return;
      }
    }

    setState(() => _isLoading = true);

    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final syncService = Provider.of<SyncService>(context, listen: false);

      final fichaCode = (widget.client['visibleCode'] ??
              widget.client['sequenceNumber'] ??
              '')
          .toString();

      final payload = {
        'clientId': widget.client['id'],
        'city': widget.client['city'] ?? '',
        'value': valor,
        'bookQuantity': _bookQuantity,
        'product': _product,
        'hasCover': _hasCover,
        'status': 'PRONTO',
        'paymentStatus': _isCrediario ? 'PARTIALLY_PAID' : 'PAID',
        'fichaNumber': fichaCode,
        'paymentMethod': paymentsList.length > 1 ? 'SPLIT' : paymentsList.first['method'],
        'payments': paymentsList,
        'reportNotes': _observacoesController.text.trim(),
        if (creditPayload != null) 'credit': creditPayload,
        if (overrideData != null && overrideData['priceOverridePin'] != null)
          'priceOverridePin': overrideData['priceOverridePin'],
        if (overrideData != null && overrideData['priceOverrideRequestId'] != null)
          'priceOverrideRequestId': overrideData['priceOverrideRequestId'],
        if (overrideData != null && overrideData['priceOverrideReason'] != null)
          'priceOverrideReason': overrideData['priceOverrideReason'],
      };

      String? saleId;
      try {
        if (_receiptPhoto != null) {
          saleId = await apiService.registerSaleWithReceipt(payload, _receiptPhoto!.path);
        } else {
          saleId = await apiService.registerSale(payload);
        }
      } on ApiRequestException catch (e) {
        if (!e.retryable) rethrow;
        File? persistedReceipt;
        final queuePayload = <String, dynamic>{...payload};
        if (_receiptPhoto != null) {
          final storageDir = await getApplicationSupportDirectory();
          final pendingDir = Directory(
              '${storageDir.path}${Platform.pathSeparator}pending_receipts');
          await pendingDir.create(recursive: true);
          persistedReceipt = await _receiptPhoto!.copy(
            '${pendingDir.path}${Platform.pathSeparator}${widget.client['id']}_receipt_${SyncService.generateUuid()}.jpg',
          );
          queuePayload['pendingReceiptPath'] = persistedReceipt.path;
        } else if (!regime.requireSaleReceiptPhoto) {
          queuePayload['receiptExempt'] = true;
        }
        final queued = await syncService.addPendingRequest('REGISTER_SALE', queuePayload);
        if (queued) {
          if (mounted) {
            setState(() {
              _isLoading = false;
              _receiptPhoto = null;
              _collectedBuyerSignatureBytes = null;
            });
            _valorVendaController.clear();
            _observacoesController.clear();
            Navigator.of(context).pop({
              'saleSuccess': true,
              'message': 'Sem confirmação do servidor. Venda salva offline aguardando sincronização.',
            });
          }
        } else {
          try {
            if (persistedReceipt != null && await persistedReceipt.exists()) {
              await persistedReceipt.delete();
            }
          } catch (_) {}
          if (mounted) {
            setState(() => _isLoading = false);
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Falha ao enfileirar venda offline. Tente novamente com conexão.'),
              backgroundColor: Colors.red,
            ));
          }
        }
        return;
      }

      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _receiptPhoto = null;
        _collectedBuyerSignatureBytes = null;
      });
      _valorVendaController.clear();
      _observacoesController.clear();

      if (saleId != null &&
          saleId.isNotEmpty &&
          CompanyFeaturesProvider.instance.current.conferenciaQrVenda) {
        await _showBuyerConfirmationSheet(
          context,
          saleId,
          clientName: widget.client['name']?.toString() ?? 'Cliente',
        );
      }

      if (mounted) {
        Navigator.of(context).pop({
          'saleSuccess': true,
          'message': 'Venda registrada com sucesso',
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro ao registrar venda: ${UIHelpers.friendlyError(e)}'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  void _takeReceiptPhoto({String? targetSaleId}) async {
    final result = await MediaPickerService().pickSaleEvidencePhoto(context);
    if (!mounted) return;
    if (result != null) {
      setState(() => _receiptPhoto = result.file);
      if (targetSaleId != null) {
        _sendReceiptForExistingSale(targetSaleId);
      }
    }
  }

  void _sendReceiptForExistingSale(String targetSaleId) async {
    if (_receiptPhoto == null) return;
    setState(() => _isLoading = true);
    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      await apiService.uploadSaleReceipt(targetSaleId, _receiptPhoto!.path);
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _receiptPhoto = null;
        _collectedBuyerSignatureBytes = null;
      });
      widget.onSuccess('Comprovante anexado com sucesso!');
      Navigator.of(context).pop({
        'saleSuccess': true,
        'message': 'Comprovante anexado com sucesso!',
      });
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro ao anexar comprovante: ${UIHelpers.friendlyError(e)}'),
              backgroundColor: Colors.red),
        );
      }
    }
  }



  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final isSold = client['outcomeStatus'] == 'SOLD';
    final isCityClosed = client['cityClosedAt'] != null;
    final List sales =
        (client['sales'] is List) ? (client['sales'] as List) : [];
    final completedSales = sales
        .where((sale) =>
            sale is Map &&
            sale['receiptUrl'] != null &&
            sale['receiptUrl'].toString().trim().isNotEmpty &&
            !isSaleFullyCancelled(Map<String, dynamic>.from(sale)))
        .toList();
    final Map<String, dynamic>? activeSale = completedSales.isNotEmpty
        ? Map<String, dynamic>.from(completedSales.first as Map)
        : null;
    final cancelledSales = sales
        .where((sale) =>
            sale is Map &&
            isSaleFullyCancelled(Map<String, dynamic>.from(sale)))
        .map((s) => Map<String, dynamic>.from(s as Map))
        .toList();

    final keyboardPadding = MediaQuery.of(context).viewInsets.bottom;

    if (isSold && activeSale != null) {
      final receiptUrl = activeSale['receiptUrl']?.toString();
      final hasReceipt = receiptUrl != null && receiptUrl.trim().isNotEmpty;
      final origCents = computeSaleOriginalCents(activeSale);
      final refundedCents = computeSaleRefundedCents(activeSale);
      final netCents = computeSaleNetCents(activeSale);
      final adjBadge = buildSaleAdjustmentBadge(activeSale);
      final activeAdjustments = (activeSale['adjustments'] is List)
          ? (activeSale['adjustments'] as List)
          : <dynamic>[];
      final saleVal = (netCents / 100.0).toStringAsFixed(2);
      final origVal = (origCents / 100.0).toStringAsFixed(2);
      final refundedVal = (refundedCents / 100.0).toStringAsFixed(2);
      final saleProd = activeSale['product']?.toString() ?? 'Book';
      final saleDate = activeSale['date'] != null
          ? activeSale['date'].toString().split('T')[0]
          : '';
      final salePay = activeSale['paymentMethod']?.toString() ?? '';

      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF1B2E24),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF00E676).withOpacity(0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded,
                      color: Color(0xFF00E676), size: 28),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Venda Já Registrada',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                  ),
                  if (adjBadge != null) adjBadge,
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const SizedBox(height: 12),
              if (refundedCents > 0) ...[
                _buildDetailRow('Valor Original', 'R\$ $origVal'),
                const SizedBox(height: 8),
                _buildDetailRow('Já Estornado / Descontado', '-R\$ $refundedVal'),
                const SizedBox(height: 8),
                _buildDetailRow('Valor Líquido Atual', 'R\$ $saleVal',
                    highlight: true),
              ] else
                _buildDetailRow('Valor da Venda', 'R\$ $saleVal',
                    highlight: true),
              const SizedBox(height: 8),
              _buildDetailRow('Produto', saleProd),
              const SizedBox(height: 8),
              _buildDetailRow('Data', saleDate),
              const SizedBox(height: 8),
              _buildDetailRow('Forma de Pagamento', salePay),
              if (widget.isAdmin && !isSaleFullyCancelled(activeSale)) ...[
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () async {
                    final result = await showAdminSaleAdjustmentModal(
                      context,
                      sale: activeSale,
                    );
                    if (result != null && mounted) {
                      setState(() {
                        final updatedSaleRaw = result['sale'];
                        if (updatedSaleRaw is Map && widget.client['sales'] is List) {
                          final updatedSale = Map<String, dynamic>.from(updatedSaleRaw);
                          final list = widget.client['sales'] as List;
                          final idx = list.indexWhere(
                              (item) => item is Map && item['id'] == updatedSale['id']);
                          if (idx != -1) {
                            list[idx] = updatedSale;
                          }
                          if ((updatedSale['saleStatus'] ?? '')
                                  .toString()
                                  .toUpperCase() ==
                              'CANCELLED') {
                            widget.client['outcomeStatus'] = 'PENDING';
                          }
                        }
                      });
                      widget.onSuccess(
                          'Estorno / cancelamento registrado com sucesso!');
                    }
                  },
                  icon: const Icon(Icons.assignment_return_rounded,
                      color: Colors.white, size: 18),
                  label: const Text(
                    'Cancelar / Estornar / Desconto',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF6B21A8),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFFA855F7)),
                    ),
                  ),
                ),
              ],
              if (activeAdjustments.isNotEmpty) ...[
                const SizedBox(height: 14),
                buildSaleAdjustmentsHistoryCard(activeAdjustments),
              ],
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const SizedBox(height: 12),
              if (activeSale['sheetPhotoUrl'] != null &&
                  activeSale['sheetPhotoUrl'].toString().trim().isNotEmpty) ...[
                const Text('Foto da Folha / Ficha:',
                    style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  height: 180,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: AuthenticatedImage(
                        url: activeSale['sheetPhotoUrl'].toString(),
                        fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              const Text('Comprovante de Pagamento:',
                  style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (hasReceipt) ...[
                Container(
                  height: 180,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child:
                        AuthenticatedImage(url: receiptUrl, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isLoading
                      ? null
                      : () => _takeReceiptPhoto(targetSaleId: activeSale['id']),
                  icon: const Icon(Icons.refresh,
                      color: Color(0xFF4FC3F7), size: 18),
                  label: const Text('Substituir Comprovante',
                      style: TextStyle(color: Color(0xFF4FC3F7))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF4FC3F7)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.orange.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                    border:
                        Border.all(color: Colors.orangeAccent.withOpacity(0.4)),
                  ),
                  child: Row(
                    children: const [
                      Icon(Icons.warning_amber_rounded,
                          color: Colors.orangeAccent, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text('Nenhum comprovante anexado a esta venda.',
                            style: TextStyle(
                                color: Colors.orangeAccent, fontSize: 12)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isLoading
                      ? null
                      : () => _takeReceiptPhoto(targetSaleId: activeSale['id']),
                  icon: const Icon(Icons.camera_alt, color: Color(0xFF4FC3F7)),
                  label: const Text('Anexar Comprovante Agora',
                      style: TextStyle(color: Color(0xFF4FC3F7))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF4FC3F7)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const SizedBox(height: 12),
              _buildBuyerConfirmationSection(activeSale['id'].toString()),
            ],
          ),
        ),
      );
    }

    if (isCityClosed) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.amber.withOpacity(0.4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.lock_outline_rounded,
                  color: Colors.amberAccent, size: 48),
              SizedBox(height: 12),
              Text('Cidade Encerrada',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text(
                'Esta cidade foi encerrada no Fechamento de Cidade. O registro de novas vendas está bloqueado para estas fichas.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + keyboardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.isAdmin && cancelledSales.isNotEmpty) ...[
            ...cancelledSales.map((cs) {
              final badge = buildSaleAdjustmentBadge(cs);
              final adjs = (cs['adjustments'] is List)
                  ? (cs['adjustments'] as List)
                  : <dynamic>[];
              final origBrl =
                  (computeSaleOriginalCents(cs) / 100.0).toStringAsFixed(2);
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: Colors.redAccent.withOpacity(0.45)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.cancel_outlined,
                              color: Colors.redAccent, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Venda anterior (R\$ $origBrl) cancelada',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          if (badge != null) badge,
                        ],
                      ),
                    ),
                    if (adjs.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      buildSaleAdjustmentsHistoryCard(adjs),
                    ],
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 4),
          const Text('Registrar Venda',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(
              'Cliente: ${widget.client['name'] ?? widget.client['id']} · Cidade: ${widget.client['city'] ?? ''}',
              style: const TextStyle(color: Color(0xFF90CAF9), fontSize: 12)),
          const SizedBox(height: 20),

          // 1. Produto (botões de múltipla escolha)
          const Text(
            'Produto (seleção múltipla)',
            style: TextStyle(
              color: Color(0xFF90CAF9),
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _visibleProductOptions.map((item) {
              final isSelected = _selectedProducts.contains(item);
              final isDefect = item == 'Defeito';
              final activeColor =
                  isDefect ? Colors.orangeAccent : const Color(0xFF4FC3F7);
              return FilterChip(
                label: Text(item),
                selected: isSelected,
                showCheckmark: true,
                checkmarkColor: Colors.black,
                selectedColor: activeColor,
                backgroundColor: Colors.white.withOpacity(0.06),
                labelStyle: TextStyle(
                  color: isSelected ? Colors.black : Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
                side: BorderSide(
                  color: isSelected ? activeColor : Colors.white24,
                ),
                onSelected: (checked) {
                  setState(() {
                    if (checked) {
                      _selectedProducts.add(item);
                    } else {
                      _selectedProducts.remove(item);
                    }
                  });
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 14),

          // 1.5 Quantidade de Books + Alerta de Preço Mínimo (quando ativo)
          Builder(
            builder: (context) {
              final regime = context.watch<CompanyFeaturesProvider>().regime;
              final minUnitCents = regime.minBookSalePriceCents ?? 0;
              final showMinBanner =
                  regime.minBookSalePriceEnabled && minUnitCents > 0;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: showMinBanner
                        ? Colors.amber.withOpacity(0.4)
                        : Colors.white12,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.menu_book_rounded,
                            color: Color(0xFF4FC3F7), size: 18),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Quantidade de Books',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline_rounded,
                              color: Colors.white70),
                          onPressed: _bookQuantity > 1
                              ? () => setState(() => _bookQuantity--)
                              : null,
                        ),
                        Text(
                          '$_bookQuantity',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline_rounded,
                              color: Color(0xFF4FC3F7)),
                          onPressed: _bookQuantity < 50
                              ? () => setState(() => _bookQuantity++)
                              : null,
                        ),
                      ],
                    ),
                    if (showMinBanner)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 2),
                        child: Text(
                          'Preço mínimo da empresa: R\$ ${((minUnitCents * _bookQuantity) / 100.0).toStringAsFixed(2)} ($_bookQuantity × R\$ ${(minUnitCents / 100.0).toStringAsFixed(2)}). Abaixo disso exige aprovação ou PIN do Admin.',
                          style: const TextStyle(
                              color: Colors.amberAccent, fontSize: 11),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 16),

          // 2. Valor da Venda
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: TextField(
              controller: _valorVendaController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                CurrencyTextInputFormatter.currency(
                    locale: 'pt_BR', symbol: r'R$')
              ],
              style: const TextStyle(color: Colors.white, fontSize: 18),
              decoration: _fieldDecoration(
                  r'Valor da Venda (R$)', Icons.attach_money_rounded),
            ),
          ),
          const SizedBox(height: 16),

          // 3. Formas de Pagamento
          _buildSplitPaymentSection(),
          const SizedBox(height: 16),

          // 4. Venda no Crediário
          if (CompanyFeaturesProvider.instance.current.crediario) ...[
            _buildCrediarioToggle(),
            if (_isCrediario) ...[
              const SizedBox(height: 16),
              _buildCrediarioDetailsSection(),
            ],
            const SizedBox(height: 16),
          ],

          // 5. Observações
          TextField(
            controller: _observacoesController,
            maxLines: 3,
            style: const TextStyle(color: Colors.white),
            decoration: _fieldDecoration('Observações', Icons.notes_rounded),
          ),

          // 6. Comprovante e Confirmação
          const SizedBox(height: 24),
          Builder(
            builder: (context) {
              final requirePhoto = context
                  .watch<CompanyFeaturesProvider>()
                  .regime
                  .requireSaleReceiptPhoto;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    requirePhoto
                        ? 'Comprovante de pagamento (obrigatório)'
                        : 'Foto do Comprovante (Opcional — Respaldo)',
                    style: TextStyle(
                      color: requirePhoto
                          ? const Color(0xFF90CAF9)
                          : const Color(0xFF34D399),
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  if (!requirePhoto)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'Maquininha integrada: você pode finalizar a venda sem foto ou tirar uma foto opcional como respaldo.',
                        style: TextStyle(color: Colors.white54, fontSize: 11.5),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (_receiptPhoto != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(_receiptPhoto!,
                          height: 140, width: double.infinity, fit: BoxFit.cover),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _takeReceiptPhoto,
                          icon: const Icon(Icons.camera_alt,
                              color: Color(0xFF4FC3F7)),
                          label: const Text('Tirar outra foto',
                              style: TextStyle(color: Color(0xFF4FC3F7))),
                        ),
                        if (!requirePhoto)
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _receiptPhoto = null),
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.redAccent),
                            label: const Text('Remover',
                                style: TextStyle(color: Colors.redAccent)),
                          ),
                      ],
                    ),
                  ] else ...[
                    OutlinedButton.icon(
                      onPressed: _takeReceiptPhoto,
                      icon: const Icon(Icons.camera_alt,
                          color: Color(0xFF4FC3F7)),
                      label: Text(
                        requirePhoto
                            ? 'Tirar foto do comprovante'
                            : 'Anexar foto opcional (respaldo)',
                        style: const TextStyle(color: Color(0xFF4FC3F7)),
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 52),
                        side: BorderSide(
                          color: requirePhoto
                              ? const Color(0xFF4FC3F7)
                              : Colors.white24,
                        ),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _confirmButton(
                    isLoading: _isLoading,
                    onPressed: _submit,
                    label: requirePhoto
                        ? 'Confirmar Venda com Comprovante'
                        : (_receiptPhoto != null
                            ? 'Confirmar Venda com Foto'
                            : 'Confirmar Venda'),
                    colors: const [Color(0xFF2E7D32), Color(0xFF66BB6A)],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {bool highlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 13)),
        Text(
          value,
          style: TextStyle(
            color: highlight ? const Color(0xFF00E676) : Colors.white,
            fontSize: highlight ? 16 : 13,
            fontWeight: highlight ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ],
    );
  }

  String _getMethodLabel(String key) {
    switch (key) {
      case 'CASH':
        return 'Dinheiro';
      case 'PIX':
        return 'Pix';
      case 'CREDIT':
        return 'Cartão de Crédito';
      case 'DEBIT':
        return 'Cartão de Débito';
      default:
        return key;
    }
  }

  IconData _getMethodIcon(String key) {
    switch (key) {
      case 'CASH':
        return Icons.attach_money;
      case 'PIX':
        return Icons.qr_code_scanner;
      case 'CREDIT':
        return Icons.credit_card;
      case 'DEBIT':
        return Icons.credit_score;
      default:
        return Icons.payment;
    }
  }

  Widget _buildCrediarioToggle() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111C2D),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _isCrediario
              ? const Color(0xFF0EA5E9)
              : Colors.white.withOpacity(0.1),
        ),
      ),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text(
          'Venda com Crediário / Parcelado',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
        subtitle: Text(
          _isCrediario
              ? 'Exige entrada mínima de R\$ 150,00 e termo assinado.'
              : 'Pagamento integral à vista no momento da venda.',
          style: TextStyle(
            color: _isCrediario ? const Color(0xFF38BDF8) : Colors.white54,
            fontSize: 12,
          ),
        ),
        value: _isCrediario,
        activeColor: const Color(0xFF38BDF8),
        activeTrackColor: const Color(0xFF0EA5E9).withOpacity(0.5),
        onChanged: (val) {
          setState(() {
            _isCrediario = val;
            if (_isCrediario && _buyerNameController.text.trim().isEmpty) {
              _buyerNameController.text = (widget.client['nome'] ?? '').toString().trim();
            }
          });
        },
      ),
    );
  }

  Widget _buildSplitPaymentSection() {
    final double valorVenda = _parseMonetary(_valorVendaController.text);
    final totalCents = (valorVenda * 100).round();

    int sumCents = 0;
    for (final entry in _selectedPaymentMethods.entries) {
      if (entry.value) {
        final ctrl = _paymentAmountControllers[entry.key]!;
        final val = _parseMonetary(ctrl.text);
        sumCents += (val * 100).round();
      }
    }

    final double somaInformada = sumCents / 100.0;
    final int diffCents = sumCents - totalCents;
    final double diffValor = (diffCents.abs()) / 100.0;
    final bool isExact = totalCents > 0 && diffCents == 0;

    final bool isDownPaymentValid =
        _isCrediario && sumCents >= 15000 && sumCents < totalCents;
    final int remainingTo150 = 15000 - sumCents;

    final bool showSuccessBorder = _isCrediario ? isDownPaymentValid : isExact;
    final bool showAlertBorder = _isCrediario
        ? (totalCents > 0 && !isDownPaymentValid)
        : (totalCents > 0 && diffCents != 0);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: showSuccessBorder
              ? const Color(0xFF00E676).withOpacity(0.5)
              : (showAlertBorder
                  ? Colors.orange.withOpacity(0.5)
                  : Colors.white12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _isCrediario
                      ? 'Formas de Pagamento da Entrada'
                      : 'Formas de Pagamento',
                  style: const TextStyle(
                    color: Color(0xFF90CAF9),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (totalCents > 0)
                Flexible(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: showSuccessBorder
                          ? const Color(0xFF00E676).withOpacity(0.15)
                          : Colors.orange.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: showSuccessBorder
                            ? const Color(0xFF00E676)
                            : Colors.orange,
                      ),
                    ),
                    child: Text(
                      _isCrediario
                          ? (isDownPaymentValid
                              ? '✓ Entrada R\$ ${somaInformada.toStringAsFixed(2)}'
                              : (sumCents < 15000
                                  ? 'Falta R\$ ${(remainingTo150 / 100.0).toStringAsFixed(2)} (Mín. R\$ 150)'
                                  : 'Entrada total (desative crediário)'))
                          : (isExact
                              ? '✓ Soma exata'
                              : (diffCents > 0
                                  ? 'Excede R\$ ${diffValor.toStringAsFixed(2)}'
                                  : 'Falta R\$ ${diffValor.toStringAsFixed(2)}')),
                      style: TextStyle(
                        color: showSuccessBorder
                            ? const Color(0xFF00E676)
                            : Colors.orange,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Builder(
            builder: (context) {
              final features = context.watch<CompanyFeaturesProvider>().current;
              final allowedKeys = _selectedPaymentMethods.keys
                  .where((k) => features.isPaymentMethodEnabled(k))
                  .toList();
              final allowMultiple = features.pagamentoMisto || _isCrediario;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isCrediario
                        ? 'A entrada (mínimo R\$ 150,00) pode combinar as formas ativas:'
                        : (allowMultiple
                            ? 'Selecione uma ou mais formas habilitadas:'
                            : 'Selecione a forma de pagamento habilitada:'),
                    style: TextStyle(
                        color: Colors.white.withOpacity(0.6), fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  ...allowedKeys.map((methodKey) {
                    final isSelected = _selectedPaymentMethods[methodKey] ?? false;
                    final label = _getMethodLabel(methodKey);
                    final icon = _getMethodIcon(methodKey);
                    final controller = _paymentAmountControllers[methodKey]!;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? Colors.white.withOpacity(0.06)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF4FC3F7).withOpacity(0.4)
                              : Colors.white10,
                        ),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Checkbox(
                                value: isSelected,
                                activeColor: const Color(0xFF4FC3F7),
                                checkColor: Colors.black,
                                onChanged: (val) {
                                  setState(() {
                                    final checked = val ?? false;
                                    if (!allowMultiple && checked) {
                                      for (final k in _selectedPaymentMethods.keys) {
                                        _selectedPaymentMethods[k] = k == methodKey;
                                      }
                                    } else {
                                      _selectedPaymentMethods[methodKey] = checked;
                                    }
                                  });
                                },
                              ),
                              Icon(icon,
                                  color: isSelected
                                      ? const Color(0xFF4FC3F7)
                                      : Colors.white54,
                                  size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    color: isSelected ? Colors.white : Colors.white70,
                                    fontWeight: isSelected
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (isSelected) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(40, 0, 10, 8),
                              child: TextField(
                                controller: controller,
                                keyboardType: const TextInputType.numberWithOptions(
                                    decimal: true),
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 14),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Valor pago em $label',
                          labelStyle: const TextStyle(
                              color: Color(0xFF90CAF9), fontSize: 12),
                          hintText: _isCrediario ? 'Mínimo R\$ 150,00' : '0,00',
                          hintStyle: const TextStyle(color: Colors.white30, fontSize: 12),
                          prefixText: 'R\$ ',
                          prefixStyle: const TextStyle(
                              color: Color(0xFF00E676),
                              fontWeight: FontWeight.bold),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.05),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                                color: Color(0xFF4FC3F7), width: 1.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
                ],
              );
            },
          ),
          const Divider(color: Colors.white12, height: 16),
          // Resumo da Composição da Venda
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.35),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: showSuccessBorder
                    ? const Color(0xFF00E676).withOpacity(0.4)
                    : (showAlertBorder
                        ? Colors.orange.withOpacity(0.4)
                        : const Color(0xFF38BDF8).withOpacity(0.3)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: const [
                    Icon(Icons.receipt_long_rounded, color: Color(0xFF38BDF8), size: 16),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Composição Detalhada da Venda',
                        style: TextStyle(
                          color: Color(0xFF38BDF8),
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Valor Total da Venda:',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'R\$ ${valorVenda.toStringAsFixed(2)}',
                      style: const TextStyle(
                          color: Color(0xFF90CAF9),
                          fontWeight: FontWeight.bold,
                          fontSize: 13),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Entrada por Forma de Pagamento:',
                  style: TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                ..._selectedPaymentMethods.entries.where((e) => e.value).map((e) {
                  final ctrl = _paymentAmountControllers[e.key]!;
                  final double val = _parseMonetary(ctrl.text);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            '  • ${_getMethodLabel(e.key)}:',
                            style: const TextStyle(color: Colors.white60, fontSize: 11),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('R\$ ${val.toStringAsFixed(2)}',
                            style: TextStyle(
                                color: val > 0 ? Colors.white : Colors.white30,
                                fontSize: 11,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  );
                }),
                const Divider(color: Colors.white10, height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _isCrediario ? 'Total Recebido na Entrada:' : 'Total Informado:',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'R\$ ${somaInformada.toStringAsFixed(2)}',
                      style: TextStyle(
                        color: showSuccessBorder
                            ? const Color(0xFF00E676)
                            : (showAlertBorder ? Colors.orange : Colors.white),
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                if (_isCrediario) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'Saldo Financiado (Crediário):',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'R\$ ${((totalCents > sumCents ? totalCents - sumCents : 0) / 100.0).toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontWeight: FontWeight.bold,
                            fontSize: 13),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Exemplo: Total R\$ 1.000; dinheiro R\$ 100; crédito R\$ 100; débito R\$ 100; Pix R\$ 100. Resultado: entrada R\$ 400 e principal financiado R\$ 600.',
                    style: TextStyle(color: Colors.white38, fontSize: 10, fontStyle: FontStyle.italic),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCrediarioDetailsSection() {
    final double valorVenda = _parseMonetary(_valorVendaController.text);
    final totalCents = (valorVenda * 100).round();
    int sumCents = 0;
    for (final entry in _selectedPaymentMethods.entries) {
      if (entry.value) {
        final ctrl = _paymentAmountControllers[entry.key]!;
        sumCents += _parseCents(ctrl.text);
      }
    }
    final financedCents = (totalCents > sumCents) ? (totalCents - sumCents) : 0;
    final desiredCents = _parseCents(_desiredInstallmentAmountController.text);

    final schedule = _calculateSchedule(
      financedCents: financedCents,
      calculationMode: _installmentCalculationMode,
      installmentsCount: _installmentsCount,
      desiredInstallmentAmountCents: desiredCents,
      periodicity: _periodicity,
      firstDate: _firstDueDate,
    );
    final activeCount = schedule.length;
    final bool isCpfValid = _validateCpf(_buyerCpfController.text);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111C2D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF0EA5E9).withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.handshake_rounded, color: Color(0xFF38BDF8), size: 20),
              SizedBox(width: 8),
              Text(
                'Condições do Crediário & Blindagem Jurídica',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.3),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Entrada Recebida',
                        style: TextStyle(color: Colors.white54, fontSize: 11)),
                    Text('R\$ ${(sumCents / 100.0).toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: Color(0xFF00E676),
                            fontWeight: FontWeight.bold,
                            fontSize: 13)),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Saldo Financiado',
                        style: TextStyle(color: Colors.white54, fontSize: 11)),
                    Text('R\$ ${(financedCents / 100.0).toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontWeight: FontWeight.bold,
                            fontSize: 14)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Seletor de Modo de Cálculo das Parcelas
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.25),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _installmentCalculationMode = 'BY_COUNT'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _installmentCalculationMode == 'BY_COUNT'
                            ? const Color(0xFF38BDF8).withOpacity(0.25)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _installmentCalculationMode == 'BY_COUNT'
                              ? const Color(0xFF38BDF8)
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        '1. Qtd. de Parcelas',
                        style: TextStyle(
                          color: _installmentCalculationMode == 'BY_COUNT' ? Colors.white : Colors.white54,
                          fontWeight: _installmentCalculationMode == 'BY_COUNT' ? FontWeight.bold : FontWeight.normal,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _installmentCalculationMode = 'BY_AMOUNT'),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _installmentCalculationMode == 'BY_AMOUNT'
                            ? const Color(0xFF38BDF8).withOpacity(0.25)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _installmentCalculationMode == 'BY_AMOUNT'
                              ? const Color(0xFF38BDF8)
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        '2. Valor por Parcela',
                        style: TextStyle(
                          color: _installmentCalculationMode == 'BY_AMOUNT' ? Colors.white : Colors.white54,
                          fontWeight: _installmentCalculationMode == 'BY_AMOUNT' ? FontWeight.bold : FontWeight.normal,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_installmentCalculationMode == 'BY_COUNT') ...[
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: DropdownButtonFormField<int>(
                    value: _installmentsCount,
                    dropdownColor: const Color(0xFF111C2D),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration:
                        _fieldDecoration('Parcelas', Icons.calendar_view_day),
                    items: List.generate(24, (i) => i + 1)
                        .map((n) => DropdownMenuItem(
                            value: n, child: Text('$n parcelas')))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _installmentsCount = val);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 5,
                  child: DropdownButtonFormField<String>(
                    value: _periodicity,
                    dropdownColor: const Color(0xFF111C2D),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: _fieldDecoration('Periodicidade', Icons.repeat),
                    items: const [
                      DropdownMenuItem(value: 'MONTHLY', child: Text('Mensal')),
                      DropdownMenuItem(
                          value: 'BIWEEKLY', child: Text('Quinzenal')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _periodicity = val;
                          _firstDueDate = DateTime.now().add(Duration(
                              days: _periodicity == 'BIWEEKLY' ? 15 : 30));
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
          ] else ...[
            Row(
              children: [
                Expanded(
                  flex: 6,
                  child: TextField(
                    controller: _desiredInstallmentAmountController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                    onChanged: (_) => setState(() {}),
                    decoration: _fieldDecoration('Valor Desejado (R\$)', Icons.payments_rounded),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: DropdownButtonFormField<String>(
                    value: _periodicity,
                    dropdownColor: const Color(0xFF111C2D),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: _fieldDecoration('Periodicidade', Icons.repeat),
                    items: const [
                      DropdownMenuItem(value: 'MONTHLY', child: Text('Mensal')),
                      DropdownMenuItem(
                          value: 'BIWEEKLY', child: Text('Quinzenal')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _periodicity = val;
                          _firstDueDate = DateTime.now().add(Duration(
                              days: _periodicity == 'BIWEEKLY' ? 15 : 30));
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Cálculo automático: $activeCount parcelas para cobrir R\$ ${(financedCents / 100.0).toStringAsFixed(2)}',
              style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 14),
          InkWell(
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _firstDueDate,
                firstDate: DateTime.now(),
                lastDate: DateTime.now().add(const Duration(days: 365)),
              );
              if (picked != null) {
                setState(() => _firstDueDate = picked);
              }
            },
            child: InputDecorator(
              decoration: _fieldDecoration(
                  'Primeiro Vencimento', Icons.calendar_today_rounded),
              child: Text(
                '${_firstDueDate.day.toString().padLeft(2, '0')}/${_firstDueDate.month.toString().padLeft(2, '0')}/${_firstDueDate.year}',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Cronograma Prévio de Vencimentos:',
            style: TextStyle(
                color: Color(0xFF90CAF9),
                fontWeight: FontWeight.bold,
                fontSize: 12),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.03),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: schedule.isEmpty
                ? const Text(
                    'Informe o valor da venda e a entrada para calcular as parcelas.',
                    style: TextStyle(color: Colors.white54, fontSize: 11))
                : Column(
                    children: schedule.map((item) {
                      final due = item['dueDate'] as DateTime;
                      final dStr =
                          '${due.day.toString().padLeft(2, '0')}/${due.month.toString().padLeft(2, '0')}/${due.year}';
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                                'Parcela ${item['number']}/$activeCount',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 12)),
                            Text('Vence em $dStr',
                                style: TextStyle(
                                    color: Colors.white.withOpacity(0.5),
                                    fontSize: 11)),
                            Text(
                                'R\$ ${(item['amount'] as double).toStringAsFixed(2)}',
                                style: const TextStyle(
                                    color: Color(0xFF38BDF8),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Dados do Comprador / Titular Financeiro:',
            style: TextStyle(
                color: Color(0xFF90CAF9),
                fontWeight: FontWeight.bold,
                fontSize: 12),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _buyerNameController,
            style: const TextStyle(color: Colors.white),
            decoration: _fieldDecoration(
                'Nome Completo do Titular *', Icons.person_rounded),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _buyerCpfController,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            onChanged: (val) {
              setState(() {});
            },
            decoration: InputDecoration(
              labelText: 'CPF do Titular *',
              labelStyle: const TextStyle(color: Color(0xFF90CAF9)),
              prefixIcon: const Icon(Icons.badge_rounded,
                  color: Color(0xFF4FC3F7), size: 18),
              suffixIcon: _buyerCpfController.text.trim().isNotEmpty
                  ? (isCpfValid
                      ? const Icon(Icons.check_circle_rounded,
                          color: Color(0xFF00E676), size: 20)
                      : const Icon(Icons.cancel_rounded,
                          color: Colors.redAccent, size: 20))
                  : null,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: _buyerCpfController.text.trim().isNotEmpty
                      ? (isCpfValid
                          ? const Color(0xFF00E676)
                          : Colors.redAccent)
                      : Colors.white.withOpacity(0.15),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide:
                    const BorderSide(color: Color(0xFF4FC3F7), width: 1.5),
              ),
              filled: true,
              fillColor: Colors.white.withOpacity(0.05),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  controller: _cepController,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _fieldDecoration(
                      'CEP *', Icons.local_post_office_outlined),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 6,
                child: TextField(
                  controller: _streetController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration:
                      _fieldDecoration('Rua / Logradouro *', Icons.home_rounded),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _numberController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration:
                      _fieldDecoration('Nº *', Icons.pin_drop_outlined),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 7,
                child: TextField(
                  controller: _neighborhoodController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _fieldDecoration(
                      'Bairro *', Icons.location_city_rounded),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 6,
                child: TextField(
                  controller: _cityController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration:
                      _fieldDecoration('Cidade *', Icons.location_on_outlined),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: TextField(
                  controller: _stateController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: _fieldDecoration('UF *', Icons.map_outlined),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _complementController,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: _fieldDecoration(
                'Complemento (opcional)', Icons.apartment_rounded),
          ),
          if (totalCents <= 0 || sumCents < 15000 || sumCents >= totalCents) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.withOpacity(0.6)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.amber, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      totalCents <= 0
                          ? 'Defina o valor da venda para desbloquear o termo de confissão de dívida.'
                          : (sumCents < 15000
                              ? 'A entrada mínima é de R\$ 150,00 (faltam R\$ ${((15000 - sumCents) / 100.0).toStringAsFixed(2)}). Ajuste a entrada para assinar o termo.'
                              : 'Entrada igual ou superior ao valor total. Desative o crediário para venda à vista.'),
                      style: const TextStyle(color: Colors.amber, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 20),
            _buildConfissaoDividaCard(totalCents, sumCents, financedCents, activeCount),
            const SizedBox(height: 16),
            const Text(
              'Assinatura Digital do Comprador *',
              style: TextStyle(
                  color: Color(0xFF90CAF9),
                  fontWeight: FontWeight.bold,
                  fontSize: 12),
            ),
            const SizedBox(height: 8),
            SignatureCollectorField(
              signatureBytes: _collectedBuyerSignatureBytes,
              onChanged: (bytes) {
                if (!mounted) return;
                setState(() => _collectedBuyerSignatureBytes = bytes);
              },
              fullscreenTitle: 'Assinatura do Cliente',
              fullscreenInstructions:
                  'Peça ao titular comprador para assinar confirmando o termo de parcelamento.',
              emptyHelperText:
                  'O titular deve assinar em tela cheia para validação do termo.',
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConfissaoDividaCard(
      int totalCents, int downPaymentCents, int financedCents, int count) {
    final buyerName = _buyerNameController.text.trim().isEmpty
        ? '[NOME DO TITULAR]'
        : _buyerNameController.text.trim();
    final buyerCpf = _buyerCpfController.text.trim().isEmpty
        ? '[CPF]'
        : _buyerCpfController.text.trim();
    final street = _streetController.text.trim();
    final number = _numberController.text.trim();
    final city = _cityController.text.trim();
    final address = (street.isNotEmpty && number.isNotEmpty)
        ? '$street, $number - $city'
        : '[ENDEREÇO COMPLETO]';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.gavel_rounded, color: Color(0xFF38BDF8), size: 16),
              SizedBox(width: 6),
              Text(
                'TERMO DE PARCELAMENTO E CONFISSÃO DE DÍVIDA',
                style: TextStyle(
                    color: Color(0xFF38BDF8),
                    fontWeight: FontWeight.bold,
                    fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final credoraName = Provider.of<ApiService>(context, listen: false).companyDisplayName ?? 'Empresa Vendedora';
              return Text(
                'Pelo presente instrumento particular, o(a) DEVEDOR(A) $buyerName, portador(a) do CPF nº $buyerCpf, residente em $address, confessa e reconhece dever à CREDORA ($credoraName) a quantia líquida e certa de R\$ ${(financedCents / 100.0).toStringAsFixed(2)}, decorrente do fornecimento de material fotográfico com valor total de R\$ ${(totalCents / 100.0).toStringAsFixed(2)}, abatida a entrada paga de R\$ ${(downPaymentCents / 100.0).toStringAsFixed(2)}.\n\nO saldo financiado será pago em $count parcelas com periodicidade ${_periodicity == "BIWEEKLY" ? "quinzenal" : "mensal"}, com primeiro vencimento em ${_firstDueDate.day.toString().padLeft(2, '0')}/${_firstDueDate.month.toString().padLeft(2, '0')}/${_firstDueDate.year}, assumindo o devedor integral responsabilidade pelo adimplemento pontual das obrigações.',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  height: 1.45,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _formatSkippedReason(String reason) {
    switch (reason) {
      case 'CLIENT_REFUSED':
        return 'Cliente recusou no momento';
      case 'NO_SIGNAL':
        return 'Sem sinal de internet no local';
      case 'CLIENT_HURRIED':
        return 'Cliente com pressa / sem tempo';
      case 'OTHER':
        return 'Outro motivo';
      default:
        return reason;
    }
  }

  Future<String?> _showSkipReasonDialog(BuildContext context) async {
    String selectedReason = 'CLIENT_REFUSED';
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF111C2D),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: const Color(0xFF38BDF8).withOpacity(0.3)),
              ),
              title: Row(
                children: const [
                  Icon(Icons.skip_next_rounded, color: Colors.amberAccent, size: 22),
                  SizedBox(width: 8),
                  Text('Pular Apresentação',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Selecione o motivo pelo qual o QR Code não foi apresentado agora. O link continuará ativo para conferência posterior pelo cliente.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 14),
                  ...[
                    {'id': 'CLIENT_REFUSED', 'label': 'Cliente recusou no momento'},
                    {'id': 'NO_SIGNAL', 'label': 'Sem sinal de internet no local'},
                    {'id': 'CLIENT_HURRIED', 'label': 'Cliente com pressa / sem tempo'},
                    {'id': 'OTHER', 'label': 'Outro motivo'},
                  ].map((opt) {
                    final isChecked = selectedReason == opt['id'];
                    return InkWell(
                      onTap: () => setDialogState(() => selectedReason = opt['id']!),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Radio<String>(
                              value: opt['id']!,
                              groupValue: selectedReason,
                              activeColor: const Color(0xFF38BDF8),
                              onChanged: (val) {
                                if (val != null) {
                                  setDialogState(() => selectedReason = val);
                                }
                              },
                            ),
                            Expanded(
                              child: Text(
                                opt['label']!,
                                style: TextStyle(
                                  color: isChecked ? Colors.white : Colors.white70,
                                  fontSize: 13,
                                  fontWeight:
                                      isChecked ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child:
                      const Text('Cancelar', style: TextStyle(color: Colors.white54)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(selectedReason),
                  child: const Text('Confirmar Motivo',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _promptSkipConfirmation(
      BuildContext context, String saleId) async {
    final reason = await _showSkipReasonDialog(context);
    if (reason == null) return;

    try {
      final api = Provider.of<ApiService>(context, listen: false);
      await api.skipBuyerConfirmation(saleId, reason: reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Convite pulado registrado com sucesso. O link permanece válido.'),
            backgroundColor: Colors.amber,
          ),
        );
        setState(() {});
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro ao registrar motivo: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Widget _buildBuyerConfirmationSection(String saleId) {
    final api = Provider.of<ApiService>(context, listen: false);

    return FutureBuilder<Map<String, dynamic>>(
      future: api.getBuyerConfirmation(saleId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF111C2D),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              children: const [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Color(0xFF38BDF8)),
                ),
                SizedBox(width: 10),
                Text('Consultando conferência do cliente...',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
              ],
            ),
          );
        }

        if (snapshot.hasError || !snapshot.hasData) {
          // Permite gerar/reabrir o QR Code caso a venda ainda não possua conferência ativa
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF111C2D),
              borderRadius: BorderRadius.circular(12),
              border:
                  Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.qr_code_2_rounded,
                        color: Color(0xFF38BDF8), size: 20),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Conferência do Pedido pelo Cliente',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Gere ou reabra o QR Code para o cliente confirmar a compra e avaliar o atendimento.',
                  style: TextStyle(color: Colors.white60, fontSize: 12),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _reopenBuyerConfirmationQr(saleId),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    label: const Text(
                      'Gerar / Reabrir QR Code de Validação',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final data = snapshot.data!;
        final status = data['status']?.toString() ?? 'PENDING';
        final isSkipped = data['isSkipped'] == true;
        final hasServiceRating = data['hasServiceRating'] == true;
        final isResponded = status == 'CONFIRMED' || status == 'UNDER_REVIEW';
        final skippedReason = data['skippedReason']?.toString();

        String statusLabel = 'Aguardando cliente';
        IconData statusIcon = Icons.hourglass_top_rounded;
        Color statusColor = const Color(0xFF38BDF8);

        if (isResponded) {
          statusLabel = hasServiceRating
              ? 'Confirmado e avaliado pelo cliente'
              : 'Resposta recebida';
          statusIcon = Icons.check_circle_outline_rounded;
          statusColor = const Color(0xFF00E676);
        } else if (isSkipped) {
          statusLabel = 'Convite pulado — aguardando confirmação';
          statusIcon = Icons.forward_to_inbox_rounded;
          statusColor = Colors.amberAccent;
        } else if (status == 'EXPIRED') {
          statusLabel = 'Link expirado';
          statusIcon = Icons.timer_off_outlined;
          statusColor = Colors.white38;
        }

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111C2D),
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: const Color(0xFF38BDF8).withOpacity(0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: const [
                  Icon(Icons.qr_code_2_rounded,
                      color: Color(0xFF38BDF8), size: 20),
                  SizedBox(width: 8),
                  Text(
                    'Conferência do Pedido pelo Cliente',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: statusColor.withOpacity(0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, color: statusColor, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      statusLabel,
                      style: TextStyle(
                        color: statusColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (isSkipped && skippedReason != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Motivo do pulo: ${_formatSkippedReason(skippedReason)}',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
              if (!isResponded) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _reopenBuyerConfirmationQr(saleId),
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    label: const Text(
                      'Gerar / Reabrir QR Code de Validação',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                if (status == 'PENDING' && !isSkipped) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _promptSkipConfirmation(context, saleId),
                      icon: const Icon(Icons.skip_next_rounded,
                          color: Colors.amberAccent, size: 16),
                      label: const Text(
                        'Pular Apresentação',
                        style:
                            TextStyle(color: Colors.amberAccent, fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Colors.amberAccent),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _reopenBuyerConfirmationQr(String saleId) async {
    final api = Provider.of<ApiService>(context, listen: false);
    try {
      final result = await api.reissueBuyerConfirmation(saleId);
      if (!mounted) return;
      if (result['alreadyResponded'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cliente já respondeu a conferência desta venda!'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
        setState(() {});
        return;
      }
      await _showBuyerConfirmationSheet(
        context,
        saleId,
        clientName: widget.client['name']?.toString() ?? 'Cliente',
      );
      if (mounted) setState(() {});
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao gerar QR Code de validação: $err'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _showBuyerConfirmationSheet(
    BuildContext context,
    String saleId, {
    String? clientName,
  }) async {
    final api = Provider.of<ApiService>(context, listen: false);
    final conf = api.lastBuyerConfirmation;
    final confirmationUrl = conf?['confirmationUrl']?.toString();
    final companyDisplayName = api.companyDisplayName ?? 'nossa equipe';

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return PopScope(
          canPop: false,
          child: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              decoration: BoxDecoration(
                color: const Color(0xFF0B131E),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(
                    color: const Color(0xFF38BDF8).withOpacity(0.35)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: const [
                        Icon(Icons.qr_code_2_rounded,
                            color: Color(0xFF00E5FF), size: 26),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Conferência de Compra pelo Cliente',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Apresente o QR Code ao cliente ${clientName != null ? "($clientName) " : ""}ou escolha uma ação explícita abaixo para concluir.',
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12, height: 1.4),
                    ),
                    const SizedBox(height: 18),
                    if (confirmationUrl != null && confirmationUrl.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF00E5FF).withOpacity(0.25),
                              blurRadius: 18,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: QrImageView(
                          data: confirmationUrl,
                          version: QrVersions.auto,
                          size: 180,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        confirmationUrl,
                        style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 11,
                            decoration: TextDecoration.underline),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: confirmationUrl));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Link copiado com sucesso!'),
                                    backgroundColor: Color(0xFF10B981),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded,
                                  color: Color(0xFF38BDF8), size: 16),
                              label: const Text('Copiar Link',
                                  style: TextStyle(
                                      color: Color(0xFF38BDF8), fontSize: 12)),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF38BDF8)),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10)),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final tplRes = await api
                                    .getCompanyWhatsAppTemplates()
                                    .catchError((_) => <String, dynamic>{});
                                final postSaleTpl =
                                    tplRes['whatsappPostSaleTemplate']
                                        ?.toString()
                                        .trim();
                                final baseMsg = (postSaleTpl != null &&
                                        postSaleTpl.isNotEmpty)
                                    ? ApiService.renderWhatsAppTemplate(
                                        postSaleTpl,
                                        cliente: clientName ?? 'Cliente',
                                        valor: '',
                                        empresa: tplRes['companyDisplayName']
                                                ?.toString() ??
                                            companyDisplayName,
                                      )
                                    : 'Olá! Confira e confirme as condições da sua compra ($companyDisplayName)';
                                final shareText =
                                    '$baseMsg pelo link seguro: $confirmationUrl';
                                await WhatsAppLauncher.open(
                                  context: context,
                                  text: shareText,
                                  copyTextOnFail: true,
                                );
                              },
                              icon: const Icon(Icons.share_rounded,
                                  color: Color(0xFF00E5FF), size: 16),
                              label: const Text('Compartilhar',
                                  style: TextStyle(
                                      color: Color(0xFF00E5FF), fontSize: 12)),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF00E5FF)),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10)),
                                padding: const EdgeInsets.symmetric(vertical: 10),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.05),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          children: const [
                            Icon(Icons.info_outline_rounded,
                                color: Color(0xFF38BDF8), size: 20),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'A conferência foi gerada e poderá ser acompanhada na consulta da venda.',
                                style:
                                    TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Divider(color: Colors.white12),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton.icon(
                          onPressed: () async {
                            final reason = await _showSkipReasonDialog(context);
                            if (reason != null) {
                              try {
                                await api.skipBuyerConfirmation(saleId,
                                    reason: reason);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Convite pulado. O link permanece válido para confirmação posterior.'),
                                      backgroundColor: Colors.amber,
                                    ),
                                  );
                                  Navigator.of(sheetContext).pop();
                                }
                              } catch (err) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content:
                                            Text('Erro ao registrar motivo: $err'),
                                        backgroundColor: Colors.red),
                                  );
                                  Navigator.of(sheetContext).pop();
                                }
                              }
                            }
                          },
                          icon: const Icon(Icons.skip_next_rounded,
                              color: Colors.amberAccent, size: 18),
                          label: const Text(
                            'Pular Apresentação',
                            style:
                                TextStyle(color: Colors.amberAccent, fontSize: 12),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00E5FF),
                            foregroundColor: const Color(0xFF0B131E),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 10),
                          ),
                          child: const Text('Concluir',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── ABA NÃO VENDA ─────────────────────────────────────────────────────────────
class _NonSaleTab extends StatefulWidget {
  final Map<String, dynamic> client;
  final void Function(String) onSuccess;
  const _NonSaleTab({required this.client, required this.onSuccess});

  @override
  State<_NonSaleTab> createState() => _NonSaleTabState();
}

class _NonSaleTabState extends State<_NonSaleTab> {
  String? _selectedReason;
  final _reasons = [
    'Sem interesse',
    'Sem condições',
    'Dados incorretos',
    'Book trocado',
    'Sem qualidade',
    'Em Viagem',
  ];
  Uint8List? _collectedSignatureBytes;
  bool _isLoading = false;

  void _submit() async {
    if (_selectedReason == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Selecione o motivo.'),
          behavior: SnackBarBehavior.floating));
      return;
    }
    if (_collectedSignatureBytes == null || _collectedSignatureBytes!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('A assinatura é obrigatória.'),
          behavior: SnackBarBehavior.floating));
      return;
    }

    final reasonToSubmit = _selectedReason!;
    setState(() => _isLoading = true);

    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final syncService = Provider.of<SyncService>(context, listen: false);

      final base64Signature = base64Encode(_collectedSignatureBytes!);

      final payload = {
        'clientId': widget.client['id'],
        'reason': reasonToSubmit,
        'signatureBase64': base64Signature,
      };

      bool savedOnline = false;
      try {
        await apiService.registerNonSale(payload);
        savedOnline = true;
      } catch (e) {
        await syncService.addPendingRequest('REGISTER_NONSALE', payload);
      }

      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _selectedReason = null;
        _collectedSignatureBytes = null;
      });
      final msg = savedOnline
          ? 'Não-venda registrada com sucesso!'
          : 'Não-venda salva no aparelho e aguardando envio.';
      Navigator.of(context).pop({
        'nonSaleSuccess': true,
        'message': msg,
      });
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro interno ao registrar não-venda: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final isSold = client['outcomeStatus'] == 'SOLD' ||
        (client['sales'] != null && (client['sales'] as List).isNotEmpty);
    final isCityClosed = client['cityClosedAt'] != null;

    if (isSold) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF00E676).withOpacity(0.3)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.check_circle_outline_rounded,
                  color: Color(0xFF00E676), size: 48),
              SizedBox(height: 12),
              Text('Ficha Já Vendida',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text(
                'Esta ficha já possui venda confirmada. Não é possível registrar não-venda.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (isCityClosed) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.amber.withOpacity(0.4)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.lock_outline_rounded,
                  color: Colors.amberAccent, size: 48),
              SizedBox(height: 12),
              Text('Cidade Encerrada',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text(
                'Esta cidade foi encerrada no Fechamento de Cidade. O registro de não-venda está bloqueado.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          const Text('Registrar Recusa (Não Venda)',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            isExpanded: true,
            value: _selectedReason,
            dropdownColor: const Color(0xFF1A1A2E),
            style: const TextStyle(color: Colors.white),
            decoration: _fieldDecoration(
                'Motivo da Recusa', Icons.report_problem_rounded),
            items: _reasons
                .map((r) => DropdownMenuItem(
                    value: r, child: Text(r, overflow: TextOverflow.ellipsis)))
                .toList(),
            onChanged: (v) => setState(() => _selectedReason = v),
          ),
          const SizedBox(height: 20),
          const Text('Assinatura do Cliente:',
              style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13)),
          const SizedBox(height: 8),
          SignatureCollectorField(
            signatureBytes: _collectedSignatureBytes,
            onChanged: (bytes) {
              if (!mounted) return;
              setState(() => _collectedSignatureBytes = bytes);
            },
            fullscreenTitle: 'Assinatura do Cliente',
            fullscreenInstructions:
                'Peça ao cliente para assinar livremente na área branca abaixo.',
          ),
          const SizedBox(height: 24),
          _confirmButton(
            isLoading: _isLoading,
            onPressed: _submit,
            label: 'Confirmar Recusa',
            colors: const [Color(0xFFB71C1C), Color(0xFFEF5350)],
          ),
        ],
      ),
    );
  }
}

// ── ABA AGENDAMENTO ───────────────────────────────────────────────────────────
class _ScheduleTab extends StatefulWidget {
  final Map<String, dynamic> client;
  final void Function(String) onSuccess;
  const _ScheduleTab({required this.client, required this.onSuccess});

  @override
  State<_ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends State<_ScheduleTab> {
  DateTime _focusedDay = DateTime.now();
  DateTime? _selectedDay;
  CalendarFormat _calendarFormat = CalendarFormat.week;
  String? _selectedTime;
  final TextEditingController _obsController = TextEditingController();
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _selectedDay = _focusedDay;
  }

  void _submit() async {
    if (_selectedDay == null || _selectedTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Selecione data e hora.'),
          behavior: SnackBarBehavior.floating));
      return;
    }
    setState(() => _isLoading = true);

    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final syncService = Provider.of<SyncService>(context, listen: false);

      final day = _selectedDay!;
      final ymd =
          '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
      final timeToSubmit = _selectedTime!;
      final brDateIso = '${ymd}T$timeToSubmit:00.000-03:00';

      final payload = {
        'clientId': widget.client['id'],
        'date': brDateIso,
        'time': timeToSubmit,
        'observation': _obsController.text.trim(),
      };

      try {
        final savedAppt = await apiService.registerAppointment(payload);
        if (mounted) {
          final existingList = (widget.client['appointments'] is List)
              ? List<dynamic>.from(widget.client['appointments'] as List)
              : <dynamic>[];
          existingList.insert(0, {
            if (savedAppt['id'] != null) 'id': savedAppt['id'],
            'date': savedAppt['date'] ?? brDateIso,
            'time': savedAppt['time'] ?? timeToSubmit,
            'observation': _obsController.text.trim(),
          });
          widget.client['appointments'] = existingList;
        }
        widget.onSuccess('Agendamento salvo com sucesso!');
      } catch (e) {
        await syncService.addPendingRequest('REGISTER_APPOINTMENT', payload);
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content:
                  Text('Agendamento salvo no aparelho e aguardando envio.'),
              backgroundColor: Colors.orange));
        widget.onSuccess('Agendamento aguardando confirmação do servidor.');
      }

      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _selectedDay = DateTime.now();
        _selectedTime = null;
      });
      _obsController.clear();
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro interno ao registrar agendamento: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Widget _buildTimeSlot(String time) {
    bool isSelected = _selectedTime == time;

    int hour = int.parse(time.split(':')[0]);
    int currentHour = DateTime.now().hour;
    int diff = (hour - currentHour).abs();

    Color neonColor = const Color(0xFF00E676);
    if (diff > 5) neonColor = const Color(0xFF00B0FF);
    if (diff > 10) neonColor = const Color(0xFFD500F9);

    double glowOpacity =
        isSelected ? 0.8 : (1.0 - (diff * 0.1)).clamp(0.1, 0.4);

    return GestureDetector(
      onTap: () => setState(() => _selectedTime = time),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2A3A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? neonColor : neonColor.withOpacity(0.3),
            width: isSelected ? 2 : 1,
          ),
          boxShadow: [
            if (isSelected)
              BoxShadow(
                color: neonColor.withOpacity(0.6),
                blurRadius: 12,
                spreadRadius: 2,
              )
            else
              BoxShadow(
                color: neonColor.withOpacity(glowOpacity),
                blurRadius: 6,
                spreadRadius: 0,
              ),
          ],
        ),
        child: Row(
          children: [
            Text(
              time,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.white70,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 16),
            Container(
              width: 2,
              height: 24,
              color: neonColor.withOpacity(0.5),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: isSelected
                  ? Text(
                      '${widget.client['name']} (Ficha: ${widget.client['visibleCode'] ?? widget.client['sequenceNumber']})',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  : Text(
                      'Horário Livre',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.4),
                        fontSize: 14,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<String> hours = List.generate(
      17,
      (i) => '${(6 + i).toString().padLeft(2, '0')}:00',
    );
    final activeAppointments = (widget.client['appointments'] is List)
        ? (widget.client['appointments'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (activeAppointments.isNotEmpty) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF00E5FF).withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: const Color(0xFF00E5FF).withOpacity(0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Agendamento Ativo na Ficha',
                    style: TextStyle(
                      color: Color(0xFF00E5FF),
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...activeAppointments.take(2).map((appt) {
                    final dtStr = _formatFichaAppointmentDateTime(appt);
                    final obs = (appt['observation'] ?? '').toString().trim();
                    return Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        obs.isNotEmpty ? '$dtStr · $obs' : dtStr,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              const Text('Agendamento',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E676).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: const Color(0xFF00E676).withOpacity(0.5)),
                ),
                child: const Text('Neon Calendar',
                    style: TextStyle(
                        color: Color(0xFF00E676),
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1E2A3A),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.3),
                  blurRadius: 8,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: LayoutBuilder(builder: (context, constraints) {
                return TableCalendar(
                  firstDay: DateTime.utc(2020, 10, 16),
                  lastDay: DateTime.utc(2030, 3, 14),
                  focusedDay: _focusedDay,
                  calendarFormat: _calendarFormat,
                  selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
                  onDaySelected: (selectedDay, focusedDay) {
                    setState(() {
                      _selectedDay = selectedDay;
                      _focusedDay = focusedDay;
                    });
                  },
                  onFormatChanged: (format) {
                    if (_calendarFormat != format) {
                      setState(() => _calendarFormat = format);
                    }
                  },
                  onPageChanged: (focusedDay) => _focusedDay = focusedDay,
                  calendarStyle: CalendarStyle(
                    defaultTextStyle: const TextStyle(color: Colors.white),
                    weekendTextStyle:
                        const TextStyle(color: Color(0xFFFF8A65)),
                    outsideTextStyle:
                        TextStyle(color: Colors.white.withOpacity(0.3)),
                    selectedDecoration: const BoxDecoration(
                      color: Color(0xFF00E676),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(color: Color(0xFF00E676), blurRadius: 10)
                      ],
                    ),
                    todayDecoration: BoxDecoration(
                      color: Colors.transparent,
                      shape: BoxShape.circle,
                      border:
                          Border.all(color: const Color(0xFF00B0FF), width: 2),
                    ),
                  ),
                  headerStyle: const HeaderStyle(
                    formatButtonVisible: false,
                    titleCentered: true,
                    titleTextStyle: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                    leftChevronIcon:
                        Icon(Icons.chevron_left, color: Colors.white),
                    rightChevronIcon:
                        Icon(Icons.chevron_right, color: Colors.white),
                  ),
                  daysOfWeekStyle: const DaysOfWeekStyle(
                    weekdayStyle: TextStyle(color: Colors.white70),
                    weekendStyle: TextStyle(color: Color(0xFFFF8A65)),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 24),
          const Text('Planilha de Horários',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ...hours.map((time) => _buildTimeSlot(time)),
          const SizedBox(height: 16),
          TextField(
            controller: _obsController,
            style: const TextStyle(color: Colors.white),
            maxLines: 3,
            decoration:
                _fieldDecoration('Observações (opcional)', Icons.notes_rounded),
          ),
          const SizedBox(height: 20),
          _confirmButton(
            isLoading: _isLoading,
            onPressed: _selectedTime != null ? _submit : null,
            label: 'Confirmar Agendamento',
            colors: _selectedTime != null
                ? const [Color(0xFF00E676), Color(0xFF00C853)]
                : const [Colors.grey, Colors.grey],
          ),
        ],
      ),
    );
  }
}

// ── ABA books ─────────────────────────────────────────────────────────────────
class _PhotosTab extends StatefulWidget {
  final String clientId;
  final void Function(String) onSuccess;
  const _PhotosTab({required this.clientId, required this.onSuccess});

  @override
  // ignore: library_private_types_in_public_api
  State<_PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends State<_PhotosTab> {
  File? _photoFile;
  bool _isUploading = false;

  void _capturePhoto() async {
    final result = await MediaPickerService().pickSaleEvidencePhoto(context);
    if (result != null) {
      setState(() => _photoFile = result.file);
    }
  }

  void _upload() async {
    if (_photoFile == null) return;
    setState(() => _isUploading = true);

    try {
      final bytes = await _photoFile!.readAsBytes();
      final base64String = base64Encode(bytes);

      final apiService = Provider.of<ApiService>(context, listen: false);
      await apiService.uploadPhoto({
        'clientId': widget.clientId,
        'photoBase64': base64String,
      });

      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _photoFile = null;
      });
      widget
          .onSuccess('Foto enviada! Será deletada automaticamente em 10 dias.');
    } catch (e) {
      setState(() => _isUploading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erro ao enviar foto: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: 4),
                  Text('books do Cliente',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold)),
                  Text(
                      'books são armazenadas por 10 dias e deletadas automaticamente.',
                      style: TextStyle(color: Color(0xFF90CAF9), fontSize: 12)),
                  SizedBox(height: 20),
                ],
              ),
            ),
            // Preview area — ocupa espaço restante
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A2535),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: const Color(0xFF4FC3F7).withOpacity(0.2)),
                  ),
                  child: _photoFile != null
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.image_rounded,
                                color: Color(0xFF4FC3F7), size: 60),
                            const SizedBox(height: 12),
                            Text(_photoFile!.path.split('/').last,
                                style: const TextStyle(
                                    color: Color(0xFF90CAF9), fontSize: 13)),
                            const SizedBox(height: 4),
                            const Text('Pronto para enviar',
                                style: TextStyle(
                                    color: Color(0xFF66BB6A),
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold)),
                          ],
                        )
                      : const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_photo_alternate_outlined,
                                color: Color(0xFF546E7A), size: 56),
                            SizedBox(height: 12),
                            Text('Nenhuma book selecionada',
                                style: TextStyle(
                                    color: Color(0xFF546E7A), fontSize: 13)),
                          ],
                        ),
                ),
              ),
            ),
            // Botões fixos na base
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isUploading ? null : _capturePhoto,
                    icon: const Icon(Icons.camera_alt_rounded,
                        color: Color(0xFF4FC3F7)),
                    label: const Text('Tirar book',
                        style: TextStyle(color: Color(0xFF4FC3F7))),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(
                          color: Color(0xFF4FC3F7), width: 1.5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _confirmButton(
                    isLoading: _isUploading,
                    onPressed: _photoFile != null ? _upload : null,
                    label: 'Enviar',
                    colors: const [Color(0xFF0288D1), Color(0xFF4FC3F7)],
                  ),
                ),
              ]),
            ),
          ],
        );
      },
    );
  }
}
