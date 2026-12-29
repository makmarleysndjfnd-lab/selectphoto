import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../servicos/servico_api.dart';
import '../utils/whatsapp_launcher.dart';

/// Central de Liberações de Preço Mínimo & CRUD de PINs de 6 Dígitos (Admin).
/// Permite:
/// - Incluir (Gerar) novo PIN offline de 6 dígitos
/// - Alterar (Editar valor/qtd/motivo e regerar PIN)
/// - Excluir (Revogar/Cancelar PIN antes do uso)
/// - Aprovar ou recusar solicitações online vindas da rua
class TelaLiberacoesPinAdmin extends StatefulWidget {
  const TelaLiberacoesPinAdmin({super.key});

  @override
  State<TelaLiberacoesPinAdmin> createState() => _TelaLiberacoesPinAdminState();
}

class _TelaLiberacoesPinAdminState extends State<TelaLiberacoesPinAdmin>
    with SingleTickerProviderStateMixin {
  static const _bg = Color(0xFF0D0714);
  static const _cardBg = Color(0xFF160D24);
  static const _accent = Color(0xFFA855F7);
  static const _accentSoft = Color(0xFFD8B4FE);
  static const _green = Color(0xFF10B981);
  static const _red = Color(0xFFEF4444);
  static const _amber = Color(0xFFF59E0B);

  final ApiService _api = ApiService();
  late final TabController _tabController;
  final NumberFormat _brl =
      NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');
  final DateFormat _dtFmt = DateFormat('dd/MM/yyyy HH:mm');

  bool _loading = true;
  String? _error;
  String _statusFilter = 'ALL'; // ALL | APPROVED | CONSUMED | CANCELLED
  List<Map<String, dynamic>> _allItems = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _api.getPriceOverrideRequests();
      if (!mounted) return;
      setState(() {
        _allItems = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _pinItems {
    return _allItems.where((item) {
      final isPin = item['isPinEntry'] == true ||
          (item['pinCodeHash'] != null &&
              item['pinCodeHash'].toString().trim().isNotEmpty);
      if (!isPin) return false;
      if (_statusFilter == 'ALL') return true;
      return (item['status'] ?? '').toString().toUpperCase() == _statusFilter;
    }).toList();
  }

  List<Map<String, dynamic>> get _onlineRequests {
    return _allItems.where((item) {
      final isPin = item['isPinEntry'] == true ||
          (item['pinCodeHash'] != null &&
              item['pinCodeHash'].toString().trim().isNotEmpty);
      return !isPin;
    }).toList();
  }

  int get _pendingOnlineCount => _onlineRequests
      .where((e) => (e['status'] ?? '').toString().toUpperCase() == 'PENDING')
      .length;

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? _red : _green,
      ),
    );
  }

  Future<void> _showGeneratedPinDialog({
    required String title,
    required String pin,
    required String formattedPin,
    required String fichaRef,
    required int qty,
    required int authorizedCents,
  }) async {
    final valorTxt = _brl.format(authorizedCents / 100.0);
    final shareText =
        'PIN de Liberação Lumora: $formattedPin\nFicha: $fichaRef · Qtd: $qty book(s) · Valor autorizado: $valorTxt\nVálido hoje (funciona offline).';

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: _accent.withOpacity(0.6)),
        ),
        title: Row(
          children: [
            const Icon(Icons.vpn_key_rounded, color: _accentSoft),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Ficha $fichaRef • $qty book(s) • $valorTxt',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
              decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _accent, width: 1.5),
              ),
              child: Text(
                formattedPin,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4,
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Envie este código de 6 dígitos ao vendedor. Ele funciona mesmo sem internet no local da venda.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 11.5),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: pin));
              _showMsg('PIN $formattedPin copiado!');
            },
            icon: const Icon(Icons.copy_rounded, color: _accentSoft, size: 18),
            label: const Text('Copiar', style: TextStyle(color: _accentSoft)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: _green,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              await WhatsAppLauncher.open(
                context: context,
                text: shareText,
                copyTextOnFail: true,
              );
            },
            icon: const Icon(Icons.share_rounded, size: 16),
            label: const Text('WhatsApp'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fechar', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }

  Future<void> _openCreateOrEditPinDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final fichaCtrl = TextEditingController(
      text: isEdit ? (existing['fichaRef'] ?? existing['clientId'] ?? '').toString() : '',
    );
    final qtyCtrl = TextEditingController(
      text: isEdit ? (existing['bookQuantity'] ?? 1).toString() : '1',
    );
    final valCtrl = TextEditingController(
      text: isEdit
          ? (((existing['requestedValueCents'] ?? 0) as num) / 100.0)
              .toStringAsFixed(2)
          : '',
    );
    final reasonCtrl = TextEditingController(
      text: isEdit ? (existing['reason'] ?? '').toString() : '',
    );
    bool submitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: _cardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: _accent.withOpacity(0.5)),
          ),
          title: Row(
            children: [
              Icon(
                isEdit ? Icons.edit_rounded : Icons.add_circle_outline_rounded,
                color: _accentSoft,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isEdit ? 'Alterar / Regerar PIN' : 'Incluir Novo PIN de Liberação',
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: fichaCtrl,
                  enabled: !isEdit,
                  style: TextStyle(color: isEdit ? Colors.white54 : Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Código ou Nº da Ficha *',
                    hintText: 'Ex: FX-1042 ou 1042',
                    labelStyle: const TextStyle(color: _accentSoft),
                    hintStyle: const TextStyle(color: Colors.white30),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: TextField(
                        controller: qtyCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: 'Qtd Books *',
                          labelStyle: const TextStyle(color: _accentSoft),
                          filled: true,
                          fillColor: _bg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 6,
                      child: TextField(
                        controller: valCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: 'Valor Autorizado (R\$) *',
                          hintText: 'Ex: 250.00',
                          labelStyle: const TextStyle(color: _accentSoft),
                          hintStyle: const TextStyle(color: Colors.white30),
                          filled: true,
                          fillColor: _bg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Motivo / Justificativa *',
                    hintText: 'Ex: Book com pequeno defeito na impressão',
                    labelStyle: const TextStyle(color: _accentSoft),
                    hintStyle: const TextStyle(color: Colors.white30),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                if (isEdit) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Ao alterar os dados, o PIN anterior é substituído por um novo código de 6 dígitos.',
                    style: TextStyle(color: _amber, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar',
                  style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      final ficha = fichaCtrl.text.trim();
                      final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                      final val = double.tryParse(
                            valCtrl.text.trim().replaceAll(',', '.'),
                          ) ??
                          0;
                      final reason = reasonCtrl.text.trim();

                      if (!isEdit && ficha.isEmpty) {
                        _showMsg('Informe o código ou número da ficha.',
                            isError: true);
                        return;
                      }
                      if (qty < 1 || qty > 100) {
                        _showMsg('Quantidade deve ser entre 1 e 100.',
                            isError: true);
                        return;
                      }
                      if (val <= 0) {
                        _showMsg('Valor autorizado deve ser maior que zero.',
                            isError: true);
                        return;
                      }
                      if (reason.length < 3) {
                        _showMsg('Informe o motivo (mín. 3 caracteres).',
                            isError: true);
                        return;
                      }

                      setDialogState(() => submitting = true);
                      try {
                        final Map<String, dynamic> resp = isEdit
                            ? await _api.updatePriceOverridePin(
                                existing['id'].toString(),
                                bookQuantity: qty,
                                authorizedValue: val,
                                reason: reason,
                              )
                            : await _api.generatePriceOverridePin(
                                fichaCode: ficha,
                                bookQuantity: qty,
                                authorizedValue: val,
                                reason: reason,
                              );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _load();
                        if (!mounted) return;
                        await _showGeneratedPinDialog(
                          title: isEdit
                              ? 'PIN Atualizado e Regerado'
                              : 'PIN Gerado com Sucesso',
                          pin: (resp['pin'] ?? '').toString(),
                          formattedPin: (resp['formattedPin'] ?? resp['pin'] ?? '')
                              .toString(),
                          fichaRef: (resp['fichaRef'] ?? ficha).toString(),
                          qty: qty,
                          authorizedCents: (val * 100).round(),
                        );
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        _showMsg(
                          e.toString().replaceFirst('Exception: ', ''),
                          isError: true,
                        );
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : Text(isEdit ? 'Salvar e Regerar PIN' : 'Gerar PIN'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeletePin(Map<String, dynamic> item) async {
    final fichaRef = (item['fichaRef'] ?? item['clientId'] ?? '').toString();
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: _red.withOpacity(0.55)),
        ),
        title: const Row(
          children: [
            Icon(Icons.delete_forever_rounded, color: _red),
            SizedBox(width: 8),
            Expanded(
              child: Text('Excluir / Revogar PIN',
                  style: TextStyle(color: Colors.white, fontSize: 16)),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Tem certeza que deseja revogar o PIN da ficha $fichaRef? Após revogado, o vendedor não conseguirá mais usar este código.',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                labelText: 'Motivo da exclusão (opcional)',
                labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                filled: true,
                fillColor: _bg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar',
                style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Revogar PIN'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _api.deletePriceOverridePin(
        item['id'].toString(),
        reason: reasonCtrl.text.trim(),
      );
      _showMsg('PIN da ficha $fichaRef revogado com sucesso.');
      await _load();
    } catch (e) {
      _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _reviewOnlineRequest(
    Map<String, dynamic> item, {
    required bool approve,
  }) async {
    String? rejReason;
    if (!approve) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _cardBg,
          title: const Text('Recusar Solicitação',
              style: TextStyle(color: Colors.white, fontSize: 16)),
          content: TextField(
            controller: ctrl,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              labelText: 'Motivo da recusa',
              labelStyle: TextStyle(color: Color(0xFF94A3B8)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar',
                  style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _red),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Recusar', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      if (ok != true) return;
      rejReason = ctrl.text.trim();
    }

    try {
      await _api.reviewPriceOverrideRequest(
        item['id'].toString(),
        decision: approve ? 'APPROVED' : 'REJECTED',
        rejectionReason: rejReason,
      );
      _showMsg(approve
          ? 'Liberação online aprovada! O vendedor já pode concluir a venda.'
          : 'Solicitação recusada.');
      await _load();
    } catch (e) {
      _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Widget _statusBadge(String status) {
    Color c;
    String label;
    switch (status.toUpperCase()) {
      case 'APPROVED':
        c = _green;
        label = 'ATIVO / LIBERADO';
        break;
      case 'CONSUMED':
        c = const Color(0xFF38BDF8);
        label = 'UTILIZADO';
        break;
      case 'CANCELLED':
        c = _red;
        label = 'EXCLUÍDO / REVOGADO';
        break;
      case 'REJECTED':
        c = _red;
        label = 'RECUSADO';
        break;
      default:
        c = _amber;
        label = 'PENDENTE';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withOpacity(0.16),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.withOpacity(0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(color: c, fontSize: 10, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildPinsTab() {
    final items = _pinItems;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _filterChip('ALL', 'Todos'),
                const SizedBox(width: 8),
                _filterChip('APPROVED', 'Ativos'),
                const SizedBox(width: 8),
                _filterChip('CONSUMED', 'Utilizados'),
                const SizedBox(width: 8),
                _filterChip('CANCELLED', 'Revogados'),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.vpn_key_off_rounded,
                            color: _accentSoft.withOpacity(0.5), size: 46),
                        const SizedBox(height: 10),
                        const Text(
                          'Nenhum PIN cadastrado neste filtro.',
                          style: TextStyle(color: Colors.white70, fontSize: 14),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Toque em "Incluir PIN" abaixo para gerar um código de 6 dígitos para o vendedor.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white38, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  color: _accent,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 88),
                    itemCount: items.length,
                    itemBuilder: (_, i) => _buildPinCard(items[i]),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _filterChip(String code, String label) {
    final active = _statusFilter == code;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: _accent,
      backgroundColor: _cardBg,
      labelStyle: TextStyle(
        color: active ? Colors.white : Colors.white70,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(color: active ? _accent : Colors.white12),
      onSelected: (_) => setState(() => _statusFilter = code),
    );
  }

  Widget _buildPinCard(Map<String, dynamic> item) {
    final status = (item['status'] ?? '').toString().toUpperCase();
    final canEditOrDelete = status == 'APPROVED' || status == 'PENDING';
    final fichaRef = (item['fichaRef'] ?? item['clientId'] ?? '-').toString();
    final clientName = (item['client'] is Map
            ? item['client']['name']
            : null)
        ?.toString();
    final qty = int.tryParse((item['bookQuantity'] ?? 1).toString()) ?? 1;
    final valCents =
        int.tryParse((item['requestedValueCents'] ?? 0).toString()) ?? 0;
    final reason = (item['reason'] ?? '').toString();
    final createdAt = DateTime.tryParse((item['createdAt'] ?? '').toString());

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: status == 'APPROVED'
              ? _accent.withOpacity(0.5)
              : Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.vpn_key_rounded, color: _accentSoft, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Ficha $fichaRef${clientName != null ? ' • $clientName' : ''}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _statusBadge(status),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$qty book(s) • Valor liberado: ${_brl.format(valCents / 100.0)}',
            style: const TextStyle(
                color: _accentSoft, fontSize: 13, fontWeight: FontWeight.w600),
          ),
          if (reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Motivo: $reason',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          if (createdAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Criado em ${_dtFmt.format(createdAt.toLocal())}${item['approvedByName'] != null ? ' • por ${item['approvedByName']}' : ''}',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
          if (canEditOrDelete) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _accentSoft,
                      side: BorderSide(color: _accent.withOpacity(0.6)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _openCreateOrEditPinDialog(existing: item),
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Alterar / Regerar',
                        style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _red,
                      side: BorderSide(color: _red.withOpacity(0.6)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _confirmDeletePin(item),
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    label: const Text('Excluir / Revogar',
                        style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOnlineRequestsTab() {
    final items = _onlineRequests;
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'Nenhuma solicitação online enviada pelos vendedores.',
          style: TextStyle(color: Colors.white60, fontSize: 13),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      color: _accent,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 88),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final item = items[i];
          final status = (item['status'] ?? '').toString().toUpperCase();
          final fichaRef =
              (item['fichaRef'] ?? item['clientId'] ?? '-').toString();
          final sellerName =
              (item['seller'] is Map ? item['seller']['name'] : 'Vendedor')
                  .toString();
          final qty =
              int.tryParse((item['bookQuantity'] ?? 1).toString()) ?? 1;
          final reqCents =
              int.tryParse((item['requestedValueCents'] ?? 0).toString()) ?? 0;
          final minCents =
              int.tryParse((item['minimumRequiredCents'] ?? 0).toString()) ?? 0;
          final reason = (item['reason'] ?? '').toString();

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: status == 'PENDING'
                    ? _amber.withOpacity(0.6)
                    : Colors.white12,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$sellerName • Ficha $fichaRef',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    _statusBadge(status),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '$qty book(s) • Solicitado: ${_brl.format(reqCents / 100.0)} (Mín.: ${_brl.format(minCents / 100.0)})',
                  style: const TextStyle(color: _accentSoft, fontSize: 12.5),
                ),
                if (reason.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Motivo: $reason',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (status == 'PENDING') ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _green,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () =>
                              _reviewOnlineRequest(item, approve: true),
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('Aprovar'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _red,
                            side: const BorderSide(color: _red),
                          ),
                          onPressed: () =>
                              _reviewOnlineRequest(item, approve: false),
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: const Text('Recusar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _cardBg,
        foregroundColor: Colors.white,
        title: const Text(
          'Liberações & PINs de Preço',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: _accent,
          labelColor: _accentSoft,
          unselectedLabelColor: Colors.white54,
          tabs: [
            const Tab(icon: Icon(Icons.vpn_key_rounded), text: 'PINs (CRUD)'),
            Tab(
              icon: Icon(
                Icons.notifications_active_rounded,
                color: _pendingOnlineCount > 0 ? _amber : null,
              ),
              text: _pendingOnlineCount > 0
                  ? 'Pedidos ($_pendingOnlineCount)'
                  : 'Pedidos Online',
            ),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _accent))
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!,
                          style: const TextStyle(color: Colors.redAccent)),
                      const SizedBox(height: 12),
                      ElevatedButton(
                          onPressed: _load, child: const Text('Tentar novamente')),
                    ],
                  ),
                )
              : TabBarView(
                  controller: _tabController,
                  children: [
                    _buildPinsTab(),
                    _buildOnlineRequestsTab(),
                  ],
                ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Incluir PIN',
            style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: () => _openCreateOrEditPinDialog(),
      ),
    );
  }
}
