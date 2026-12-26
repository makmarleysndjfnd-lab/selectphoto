import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';
import '../servicos/servico_api.dart';
import 'tela_detalhes_cliente_vendedor.dart';

/// Workspace dedicado para empresas em Modo Vendedor Solo (funcionariosEquipes = false)
/// ou sem ciclo de lotes (rotasLotes = false).
/// Permite cadastrar fichas avulsas/compradas diretamente prontas para venda
/// e abrir o fluxo completo de Venda / Não-Venda / Agendamento / Boleto na mesma conta.
class VisaoFichasSoloAdmin extends StatefulWidget {
  final VoidCallback? onOpenCrediario;
  final VoidCallback? onOpenHistoricoVendas;
  final VoidCallback? onOpenSaudeFinanceira;

  const VisaoFichasSoloAdmin({
    super.key,
    this.onOpenCrediario,
    this.onOpenHistoricoVendas,
    this.onOpenSaudeFinanceira,
  });

  @override
  State<VisaoFichasSoloAdmin> createState() => _VisaoFichasSoloAdminState();
}

class _VisaoFichasSoloAdminState extends State<VisaoFichasSoloAdmin> {
  final ApiService _api = ApiService();
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _clients = [];
  String _statusFilter = 'PENDING'; // PENDING | SOLD | NON_SALE | ALL

  @override
  void initState() {
    super.initState();
    _loadClients();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadClients() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await _api.getAllClients(limit: 500);
      final list = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setState(() {
        _clients = list;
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

  bool _isSold(Map<String, dynamic> c) {
    final outcome = (c['outcomeStatus'] ?? '').toString().toUpperCase();
    final bookStatus = (c['bookStatus'] ?? '').toString().toUpperCase();
    return outcome == 'SOLD' || bookStatus == 'SOLD';
  }

  bool _isNonSale(Map<String, dynamic> c) {
    final outcome = (c['outcomeStatus'] ?? '').toString().toUpperCase();
    return outcome == 'NON_SALE' && !_isSold(c);
  }

  List<Map<String, dynamic>> get _filteredClients {
    final q = _searchController.text.trim().toLowerCase();
    return _clients.where((c) {
      final sold = _isSold(c);
      final nonSale = _isNonSale(c);
      if (_statusFilter == 'PENDING' && (sold || nonSale)) return false;
      if (_statusFilter == 'SOLD' && !sold) return false;
      if (_statusFilter == 'NON_SALE' && !nonSale) return false;
      if (q.isEmpty) return true;
      final name = (c['name'] ?? '').toString().toLowerCase();
      final code = (c['visibleCode'] ?? c['sequenceNumber'] ?? '')
          .toString()
          .toLowerCase();
      final city = (c['city'] ?? '').toString().toLowerCase();
      final phone = (c['phone1'] ?? '').toString().toLowerCase();
      return name.contains(q) ||
          code.contains(q) ||
          city.contains(q) ||
          phone.contains(q);
    }).toList();
  }

  Future<void> _openCreateDirectFichaDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final cityCtrl = TextEditingController();
    final stateCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final streetCtrl = TextEditingController();
    final neighborhoodCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    bool submitting = false;

    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.5)),
          ),
          title: const Row(
            children: [
              Icon(Icons.add_card_rounded, color: Color(0xFFA855F7), size: 22),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Nova Ficha Direta',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Cadastre rapidamente sua ficha comprada/avulsa. Ela já entra liberada para venda imediata.',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                ),
                const SizedBox(height: 10),
                _dialogField(nameCtrl, 'Nome do Cliente *'),
                _dialogField(phoneCtrl, 'Telefone / WhatsApp',
                    keyboardType: TextInputType.phone),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _dialogField(cityCtrl, 'Cidade'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _dialogField(stateCtrl, 'UF'),
                    ),
                  ],
                ),
                _dialogField(codeCtrl, 'Nº / Código da Ficha (opcional)'),
                _dialogField(streetCtrl, 'Endereço / Rua'),
                _dialogField(neighborhoodCtrl, 'Bairro'),
                _dialogField(notesCtrl, 'Observações'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar',
                  style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Informe o nome do cliente.'),
                            backgroundColor: Colors.orange,
                          ),
                        );
                        return;
                      }
                      setDialogState(() => submitting = true);
                      try {
                        final res = await _api.createDirectClient({
                          'name': nameCtrl.text.trim(),
                          if (phoneCtrl.text.trim().isNotEmpty)
                            'phone1': phoneCtrl.text.trim(),
                          if (cityCtrl.text.trim().isNotEmpty)
                            'city': cityCtrl.text.trim(),
                          if (stateCtrl.text.trim().isNotEmpty)
                            'state': stateCtrl.text.trim().toUpperCase(),
                          if (codeCtrl.text.trim().isNotEmpty)
                            'sequenceNumber': codeCtrl.text.trim(),
                          if (streetCtrl.text.trim().isNotEmpty)
                            'street': streetCtrl.text.trim(),
                          if (neighborhoodCtrl.text.trim().isNotEmpty)
                            'neighborhood': neighborhoodCtrl.text.trim(),
                          if (notesCtrl.text.trim().isNotEmpty)
                            'notes': notesCtrl.text.trim(),
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop(res);
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                e.toString().replaceFirst('Exception: ', ''),
                              ),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
              icon: submitting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.check_rounded, size: 18),
              label: const Text('Salvar e Liberar'),
            ),
          ],
        ),
      ),
    );

    if (created != null && mounted) {
      await _loadClients();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Ficha "${created['name']}" cadastrada! Abrindo tela de venda...',
          ),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      await _openClientSaleFlow(created);
    }
  }

  Widget _dialogField(
    TextEditingController ctrl,
    String label, {
    TextInputType? keyboardType,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: ctrl,
        keyboardType: keyboardType,
        style: const TextStyle(color: Colors.white, fontSize: 13.5),
        decoration: InputDecoration(
          isDense: true,
          labelText: label,
          labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
          enabledBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: Color(0xFF2D1B4E)),
          ),
          focusedBorder: const UnderlineInputBorder(
            borderSide: BorderSide(color: Color(0xFFA855F7)),
          ),
        ),
      ),
    );
  }

  Future<void> _openClientSaleFlow(Map<String, dynamic> client) async {
    final normalized = Map<String, dynamic>.from(client);
    normalized['nome'] ??= client['name'];
    normalized['ficha'] ??= client['visibleCode'] ?? client['sequenceNumber'];
    normalized['cidade'] ??= client['city'];
    normalized['telefone'] ??= client['phone1'];

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerClientDetailScreen(
          clientData: normalized,
          isAdmin: true,
        ),
      ),
    );
    if (mounted) {
      _loadClients();
    }
  }

  @override
  Widget build(BuildContext context) {
    final features = context.watch<CompanyFeaturesProvider>().current;
    final pendingCount =
        _clients.where((c) => !_isSold(c) && !_isNonSale(c)).length;
    final soldCount = _clients.where(_isSold).length;
    final nonSaleCount = _clients.where(_isNonSale).length;
    final visible = _filteredClients;

    return Scaffold(
      backgroundColor: const Color(0xFF0D0714),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFFA855F7),
        foregroundColor: Colors.white,
        onPressed: _openCreateDirectFichaDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Nova Ficha',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: RefreshIndicator(
        color: const Color(0xFFA855F7),
        backgroundColor: const Color(0xFF160D24),
        onRefresh: _loadClients,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 92),
          children: [
            // Banner de Modo Enxuto / Vendedor Solo
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    Color(0xFF1E1035),
                    Color(0xFF160D24),
                  ],
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bolt_rounded, color: Color(0xFF38BDF8), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          features.soloMode
                              ? 'Minhas Fichas & Vendas (Modo Solo)'
                              : 'Fichas Diretas & Vendas',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _loadClients,
                        icon: const Icon(Icons.refresh_rounded,
                            color: Color(0xFFD8B4FE), size: 20),
                        tooltip: 'Atualizar',
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Cadastre suas fichas avulsas ou toque em qualquer ficha abaixo para registrar venda, assinatura, comprovante e boletos.',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (features.crediario && widget.onOpenCrediario != null)
                        _shortcutChip(
                          Icons.credit_score_rounded,
                          features.boletosAsaas ? 'Crediário & Boletos' : 'Crediário',
                          const Color(0xFF38BDF8),
                          widget.onOpenCrediario!,
                        ),
                      if (widget.onOpenHistoricoVendas != null)
                        _shortcutChip(
                          Icons.point_of_sale_rounded,
                          'Histórico Vendas',
                          const Color(0xFF10B981),
                          widget.onOpenHistoricoVendas!,
                        ),
                      if (features.saudeEmpresa &&
                          widget.onOpenSaudeFinanceira != null)
                        _shortcutChip(
                          Icons.attach_money_rounded,
                          'Financeiro',
                          const Color(0xFFA855F7),
                          widget.onOpenSaudeFinanceira!,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Busca + Filtros
            TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF160D24),
                prefixIcon: const Icon(Icons.search_rounded,
                    color: Color(0xFF94A3B8), size: 18),
                hintText: 'Buscar por nome, código, cidade ou telefone...',
                hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFF2D1B4E)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFF2D1B4E)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFA855F7)),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _filterChip('PENDING', 'Para Vender ($pendingCount)'),
                  const SizedBox(width: 8),
                  _filterChip('SOLD', 'Vendidas ($soldCount)'),
                  if (features.naoVenda) ...[
                    const SizedBox(width: 8),
                    _filterChip('NON_SALE', 'Não-Venda ($nonSaleCount)'),
                  ],
                  const SizedBox(width: 8),
                  _filterChip('ALL', 'Todas (${_clients.length})'),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (_loading)
              const Padding(
                padding: EdgeInsets.all(36),
                child: Center(
                  child: CircularProgressIndicator(color: Color(0xFFA855F7)),
                ),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFEF4444).withOpacity(0.4)),
                ),
                child: Column(
                  children: [
                    Text(_error!, style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _loadClients,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              )
            else if (visible.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF160D24),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFF2D1B4E)),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.contact_page_outlined,
                        color: Color(0xFFA855F7), size: 42),
                    SizedBox(height: 10),
                    Text(
                      'Nenhuma ficha neste filtro',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Toque em "+ Nova Ficha" para cadastrar uma ficha comprada e iniciar sua venda.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                    ),
                  ],
                ),
              )
            else
              ...visible.map(_buildClientCard),
          ],
        ),
      ),
    );
  }

  Widget _shortcutChip(
    IconData icon,
    String label,
    Color color,
    VoidCallback onTap,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withOpacity(0.14),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withOpacity(0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 15),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String code, String label) {
    final selected = _statusFilter == code;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.white : const Color(0xFFD8B4FE),
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      selected: selected,
      selectedColor: const Color(0xFFA855F7),
      backgroundColor: const Color(0xFF160D24),
      side: BorderSide(
        color: selected ? const Color(0xFFA855F7) : const Color(0xFF2D1B4E),
      ),
      onSelected: (_) => setState(() => _statusFilter = code),
    );
  }

  Widget _buildClientCard(Map<String, dynamic> c) {
    final sold = _isSold(c);
    final nonSale = _isNonSale(c);
    final code = (c['visibleCode'] ?? c['sequenceNumber'] ?? 'S/N').toString();
    final city = (c['city'] ?? '').toString();
    final phone = (c['phone1'] ?? '').toString();

    final Color badgeColor = sold
        ? const Color(0xFF10B981)
        : (nonSale ? const Color(0xFFF59E0B) : const Color(0xFFA855F7));
    final String badgeText = sold
        ? 'VENDIDA'
        : (nonSale ? 'NÃO-VENDA' : 'DISPONÍVEL');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: badgeColor.withOpacity(0.35)),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        onTap: () => _openClientSaleFlow(c),
        leading: CircleAvatar(
          backgroundColor: badgeColor.withOpacity(0.18),
          child: Icon(
            sold
                ? Icons.check_circle_rounded
                : (nonSale
                    ? Icons.cancel_outlined
                    : Icons.sell_rounded),
            color: badgeColor,
            size: 20,
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                (c['name'] ?? 'Cliente').toString(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.16),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  color: badgeColor,
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            [
              'Ficha: $code',
              if (city.isNotEmpty) city,
              if (phone.isNotEmpty) phone,
            ].join(' • '),
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white54),
      ),
    );
  }
}
