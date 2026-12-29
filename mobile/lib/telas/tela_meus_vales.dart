import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../servicos/servico_api.dart';
import '../widgets/fullscreen_signature_screen.dart';
import 'tela_arquivo_pdfs_365d.dart';

class TelaMeusVales extends StatefulWidget {
  const TelaMeusVales({super.key});

  @override
  State<TelaMeusVales> createState() => _TelaMeusValesState();
}

class _TelaMeusValesState extends State<TelaMeusVales> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  String? _error;
  Map<String, dynamic>? _data;

  static const Color _bgDark = Color(0xFF0B131E);
  static const Color _cardDark = Color(0xFF111C2D);
  static const Color _cyan = Color(0xFF00E5FF);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await _api.getMyAdvances();
      if (!mounted) return;
      setState(() {
        _data = res;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  String _fmtCents(int cents) {
    return NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$')
        .format(cents / 100.0);
  }

  Future<void> _openRequestAdvanceModal() async {
    final valCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    bool submitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: _cardDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: _cyan.withOpacity(0.5)),
          ),
          title: const Row(
            children: [
              Icon(Icons.request_quote_rounded, color: _cyan),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Solicitar Vale (com Assinatura)',
                  style: TextStyle(color: Colors.white, fontSize: 15.5),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Informe o valor e o motivo. Você assinará em tela cheia e o pedido seguirá para aprovação do Admin.',
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Valor do Vale (R\$) *',
                  labelStyle: const TextStyle(color: _cyan),
                  filled: true,
                  fillColor: _bgDark,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                maxLines: 2,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Motivo / Descrição *',
                  hintText: 'Ex: Adiantamento de viagem / combustível',
                  labelStyle: const TextStyle(color: _cyan),
                  hintStyle: const TextStyle(color: Colors.white30),
                  filled: true,
                  fillColor: _bgDark,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar',
                  style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _cyan,
                foregroundColor: Colors.black,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      final amount = double.tryParse(
                              valCtrl.text.trim().replaceAll(',', '.')) ??
                          0;
                      final desc = descCtrl.text.trim();
                      if (amount <= 0 || desc.length < 3) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Informe valor válido e motivo (mín. 3 caracteres).'),
                            backgroundColor: Colors.orange,
                          ),
                        );
                        return;
                      }
                      final bytes = await FullscreenSignatureScreen.open(
                        context,
                        title: 'Assinatura do Vale',
                        instructions:
                            'Confirmo a solicitação do vale de ${_fmtCents((amount * 100).round())} ($desc) para desconto no fechamento.',
                      );
                      if (bytes == null || bytes.isEmpty) return;

                      setDialogState(() => submitting = true);
                      try {
                        await _api.requestStaffAdvance(
                          amount: amount,
                          description: desc,
                          signatureDataUrl:
                              'data:image/png;base64,${base64Encode(bytes)}',
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                  'Solicitação de vale enviada para aprovação do Admin!'),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                        _load();
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e
                                  .toString()
                                  .replaceFirst('Exception: ', '')),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Assinar e Enviar',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _signRemoteAdvance(Map<String, dynamic> entry) async {
    final amt = int.tryParse((entry['amountCents'] ?? 0).toString()) ?? 0;
    final notes = (entry['notes'] ?? 'Vale').toString();
    final bytes = await FullscreenSignatureScreen.open(
      context,
      title: 'Assinar Vale Lançado',
      instructions:
          'Confirmo o recebimento do vale de ${_fmtCents(amt)} ($notes). Um PDF oficial será salvo por 365 dias.',
    );
    if (bytes == null || bytes.isEmpty) return;
    try {
      await _api.signStaffAdvance(
        entry['id'].toString(),
        signatureDataUrl: 'data:image/png;base64,${base64Encode(bytes)}',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Vale assinado com sucesso e PDF gerado!'),
            backgroundColor: Colors.green,
          ),
        );
      }
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  String _categoryLabel(String category) {
    switch (category.toUpperCase()) {
      case 'CLOSING_SHORTFALL':
        return 'Pendência de Fechamento';
      case 'PERSONAL_ADVANCE':
        return 'Vale Pessoal';
      case 'ROUTE_ADVANCE':
        return 'Adiantamento de Rota / Viagem';
      case 'ADJUSTMENT_DIVERGENCE':
        return 'Divergência / Ajuste';
      case 'TRIP_EVENT_ADVANCE':
        return 'Adiantamento Viagem / Evento';
      case 'ROUTE_EXPENSE':
        return 'Despesa / Custeio em Rota';
      case 'SETTLEMENT':
        return 'Abatimento / Quitação';
      default:
        return category;
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = (_data?['summary'] as Map?) ?? {};
    final companyCfg = (_data?['companyConfig'] as Map?) ?? {};
    final entries = (_data?['entries'] as List?) ?? [];

    final openCents =
        int.tryParse((summary['totalOpenCents'] ?? 0).toString()) ?? 0;
    final debitsCents =
        int.tryParse((summary['totalDebitsCents'] ?? 0).toString()) ?? 0;
    final creditsCents =
        int.tryParse((summary['totalCreditsCents'] ?? 0).toString()) ?? 0;
    final hasAlert = summary['hasAlert'] == true;
    final pixKey = (companyCfg['companyPixKey'] ?? '').toString().trim();
    final pixType = (companyCfg['companyPixKeyType'] ?? '').toString().trim();
    final df = DateFormat('dd/MM/yyyy HH:mm');

    return Scaffold(
      backgroundColor: _bgDark,
      appBar: AppBar(
        backgroundColor: _cardDark,
        title: const Text(
          'Meus Vales / Pendências',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        iconTheme: const IconThemeData(color: _cyan),
        actions: [
          IconButton(
            icon: const Icon(Icons.picture_as_pdf_rounded, color: _cyan),
            tooltip: 'Meus PDFs (365 dias)',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TelaArquivoPdfs365d(isAdmin: false),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: _cyan),
            onPressed: _load,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _cyan,
        foregroundColor: Colors.black,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Solicitar Vale',
            style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _openRequestAdvanceModal,
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        color: _cyan,
        backgroundColor: _cardDark,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: _cyan))
            : _error != null
                ? ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const Icon(Icons.error_outline,
                          color: Colors.redAccent, size: 46),
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: _cardDark,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: hasAlert
                                ? const Color(0xFFEF4444)
                                : _cyan.withOpacity(0.5),
                            width: 1.4,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'SALDO DEVEDOR ATUAL',
                                  style: TextStyle(
                                    color: Color(0xFF4FC3F7),
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: _cyan.withOpacity(0.14),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Somente Leitura',
                                    style: TextStyle(
                                        color: _cyan,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _fmtCents(openCents),
                              style: TextStyle(
                                color: hasAlert
                                    ? const Color(0xFFEF4444)
                                    : (openCents > 0
                                        ? const Color(0xFFF59E0B)
                                        : const Color(0xFF22C55E)),
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Total de vales: ${_fmtCents(debitsCents)} · Total abatido: ${_fmtCents(creditsCents)}',
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 12),
                            ),
                            if (pixKey.isNotEmpty) ...[
                              const Divider(color: Colors.white12, height: 22),
                              Row(
                                children: [
                                  const Icon(Icons.pix, color: _cyan, size: 16),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Pix da Empresa${pixType.isNotEmpty ? ' ($pixType)' : ''}: $pixKey',
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 12),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.copy,
                                        color: _cyan, size: 16),
                                    onPressed: () {
                                      Clipboard.setData(
                                          ClipboardData(text: pixKey));
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                            content: Text('Pix copiado!')),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'LINHA DO TEMPO DE LANÇAMENTOS',
                        style: TextStyle(
                          color: Color(0xFF4FC3F7),
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.9,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (entries.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: _cardDark,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Text(
                            'Nenhum vale ou pendência registrado para você.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white54),
                          ),
                        )
                      else
                        ...entries.map((raw) {
                          final e = Map<String, dynamic>.from(raw as Map);
                          final isCredit = e['direction'] == 'CREDIT';
                          final amtCents =
                              int.tryParse((e['amountCents'] ?? 0).toString()) ?? 0;
                          final dt = DateTime.tryParse(
                                  (e['createdAt'] ?? '').toString())
                              ?.toLocal();
                          final notes = (e['notes'] ?? '').toString().trim();
                          final batchName = e['batch']?['name']?.toString();
                          final color = isCredit
                              ? const Color(0xFF22C55E)
                              : const Color(0xFFF59E0B);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _cardDark,
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: color.withOpacity(0.35)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      isCredit
                                          ? Icons.arrow_downward_rounded
                                          : Icons.arrow_upward_rounded,
                                      color: color,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        _categoryLabel(
                                            (e['category'] ?? '').toString()),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      '${isCredit ? '-' : '+'} ${_fmtCents(amtCents)}',
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                                if ((e['status'] ?? '').toString() ==
                                    'PENDING_STAFF_SIGNATURE' ||
                                    (e['status'] ?? '').toString() ==
                                        'PENDING_SIGNATURE') ...[
                                  const SizedBox(height: 6),
                                  SizedBox(
                                    width: double.infinity,
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(0xFFF59E0B),
                                        foregroundColor: Colors.black,
                                      ),
                                      onPressed: () => _signRemoteAdvance(e),
                                      icon: const Icon(Icons.draw_rounded,
                                          size: 16),
                                      label: const Text(
                                        'Assinar Vale Agora',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ),
                                ] else if ((e['status'] ?? '').toString() ==
                                    'PENDING_ADMIN_APPROVAL') ...[
                                  const Padding(
                                    padding: EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Aguardando aprovação do Admin',
                                      style: TextStyle(
                                          color: Color(0xFF38BDF8),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 4),
                                Text(
                                  dt != null ? df.format(dt) : '-',
                                  style: const TextStyle(
                                      color: Colors.white54, fontSize: 11),
                                ),
                                if (batchName != null && batchName.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      'Lote: $batchName',
                                      style: const TextStyle(
                                          color: _cyan, fontSize: 11),
                                    ),
                                  ),
                                if (notes.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      notes,
                                      style: const TextStyle(
                                          color: Colors.white70, fontSize: 12),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
      ),
    );
  }
}
