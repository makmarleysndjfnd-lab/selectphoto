import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../servicos/servico_api.dart';
import '../widgets/fullscreen_signature_screen.dart';
import 'tela_arquivo_pdfs_365d.dart';

/// Extrato Mensal do Funcionário + Assinaturas Remotas Pendentes (Vales & Multas)
/// + Repasse de Espécie do Dia (100% no regime mensal) + Acesso aos PDFs (365 dias).
class TelaExtratoMensalVendedor extends StatefulWidget {
  const TelaExtratoMensalVendedor({super.key});

  @override
  State<TelaExtratoMensalVendedor> createState() =>
      _TelaExtratoMensalVendedorState();
}

class _TelaExtratoMensalVendedorState extends State<TelaExtratoMensalVendedor> {
  static const _bg = Color(0xFF0F1923);
  static const _card = Color(0xFF111C2D);
  static const _cyan = Color(0xFF38BDF8);
  static const _green = Color(0xFF10B981);
  static const _amber = Color(0xFFF59E0B);
  static const _red = Color(0xFFEF4444);

  final ApiService _api = ApiService();
  final NumberFormat _brl =
      NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');
  final DateFormat _ymd = DateFormat('yyyy-MM-dd');

  bool _loading = true;
  String? _error;
  String? _activeCycleKey;
  Map<String, dynamic>? _extract;
  List<Map<String, dynamic>> _pendingAdvances = [];
  List<Map<String, dynamic>> _pendingAdjustments = [];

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
      final results = await Future.wait([
        _api.getMyMonthlyExtract(cycleKey: _activeCycleKey),
        _api.getPendingStaffSignatures(),
      ]);
      final ext = results[0];
      final pend = results[1];
      if (!mounted) return;
      setState(() {
        _extract = ext;
        if (ext['cycle'] is Map && ext['cycle']['cycleKey'] != null) {
          _activeCycleKey = ext['cycle']['cycleKey'].toString();
        }
        _pendingAdvances = ((pend['pendingAdvances'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _pendingAdjustments = ((pend['pendingAdjustments'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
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

  void _shiftMonth(int delta) {
    final curStart = (_extract?['cycle'] is Map)
        ? DateTime.tryParse((_extract!['cycle']['startYmd'] ?? '').toString())
        : null;
    final base = curStart ?? DateTime.now();
    final nextStart = DateTime(base.year, base.month + delta, base.day);
    final cycleDay = int.tryParse(
          (_extract?['closingCycleDay'] ?? 1).toString(),
        ) ??
        1;
    if (cycleDay == 0 || cycleDay == 1) {
      final lastDay = DateTime(nextStart.year, nextStart.month + 1, 0).day;
      final s = DateTime(nextStart.year, nextStart.month, 1);
      final e = DateTime(nextStart.year, nextStart.month, lastDay);
      _activeCycleKey = '${_ymd.format(s)}_${_ymd.format(e)}';
    } else {
      final s = DateTime(nextStart.year, nextStart.month, cycleDay);
      final e = DateTime(nextStart.year, nextStart.month + 1, cycleDay - 1);
      _activeCycleKey = '${_ymd.format(s)}_${_ymd.format(e)}';
    }
    _load();
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? _red : _green,
      ),
    );
  }

  Future<void> _signPendingAdvance(Map<String, dynamic> item) async {
    final amt = int.tryParse((item['amountCents'] ?? 0).toString()) ?? 0;
    final notes = (item['notes'] ?? 'Vale / Adiantamento').toString();
    final bytes = await FullscreenSignatureScreen.open(
      context,
      title: 'Assinar Vale',
      instructions:
          'Confirmo o recebimento do vale de ${_brl.format(amt / 100.0)} ($notes). Um PDF oficial será arquivado por 365 dias.',
    );
    if (bytes == null || bytes.isEmpty) return;
    try {
      await _api.signStaffAdvance(
        item['id'].toString(),
        signatureDataUrl: 'data:image/png;base64,${base64Encode(bytes)}',
      );
      _showMsg('Vale assinado e comprovante PDF gerado!');
      _load();
    } catch (e) {
      _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _signPendingAdjustment(Map<String, dynamic> item) async {
    final amt = int.tryParse((item['amountCents'] ?? 0).toString()) ?? 0;
    final desc = (item['description'] ?? 'Desconto Extra').toString();
    final bytes = await FullscreenSignatureScreen.open(
      context,
      title: 'Assinar Ciência de Desconto',
      instructions:
          'Confirmo ciência do desconto de ${_brl.format(amt / 100.0)} ($desc) no fechamento mensal. Um PDF oficial será gerado.',
    );
    if (bytes == null || bytes.isEmpty) return;
    try {
      await _api.signMonthlyAdjustment(
        item['id'].toString(),
        signatureDataUrl: 'data:image/png;base64,${base64Encode(bytes)}',
      );
      _showMsg('Desconto assinado e PDF salvo no seu arquivo!');
      _load();
    } catch (e) {
      _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _openCashRepasseDialog() async {
    final cashCtrl = TextEditingController();
    final transferredCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String mode = 'DEPOSIT_RECEIPT'; // DEPOSIT_RECEIPT | CONVERT_TO_ADVANCE
    File? receiptPhoto;
    bool submitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: _card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: _cyan.withOpacity(0.5)),
          ),
          title: const Row(
            children: [
              Icon(Icons.payments_rounded, color: _cyan),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Repasse de Espécie (100% do Dia)',
                  style: TextStyle(color: Colors.white, fontSize: 15.5),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'No regime mensal, 100% do dinheiro físico recebido em vendas pertence à empresa. Você pode informar o repasse/depósito com foto do comprovante ou converter o valor retido em Vale assinado.',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: mode,
                  dropdownColor: _card,
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                  decoration: InputDecoration(
                    labelText: 'Ação sobre o Dinheiro do Dia',
                    labelStyle: const TextStyle(color: _cyan),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'DEPOSIT_RECEIPT',
                      child: Text('Repasse / Depósito à Empresa'),
                    ),
                    DropdownMenuItem(
                      value: 'CONVERT_TO_ADVANCE',
                      child: Text('Ficar com o Valor como Vale (Assinar)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => mode = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cashCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Total em Espécie Recebido Hoje (R\$) *',
                    labelStyle: const TextStyle(color: _cyan),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                if (mode == 'DEPOSIT_RECEIPT') ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: transferredCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Valor Efetivamente Repassado (R\$) *',
                      labelStyle: const TextStyle(color: _cyan),
                      filled: true,
                      fillColor: _bg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (receiptPhoto != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        receiptPhoto!,
                        height: 120,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: submitting
                              ? null
                              : () => setDialogState(() => receiptPhoto = null),
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.redAccent, size: 16),
                          label: const Text('Remover foto',
                              style: TextStyle(
                                  color: Colors.redAccent, fontSize: 11.5)),
                        ),
                      ],
                    ),
                  ] else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _cyan,
                              side: BorderSide(color: _cyan.withOpacity(0.55)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: submitting
                                ? null
                                : () async {
                                    final picked = await ImagePicker().pickImage(
                                      source: ImageSource.camera,
                                      maxWidth: 1600,
                                      imageQuality: 80,
                                    );
                                    if (picked != null) {
                                      setDialogState(() =>
                                          receiptPhoto = File(picked.path));
                                    }
                                  },
                            icon: const Icon(Icons.camera_alt_rounded, size: 16),
                            label: const Text('Câmera',
                                style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _cyan,
                              side: BorderSide(color: _cyan.withOpacity(0.55)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: submitting
                                ? null
                                : () async {
                                    final picked = await ImagePicker().pickImage(
                                      source: ImageSource.gallery,
                                      maxWidth: 1600,
                                      imageQuality: 80,
                                    );
                                    if (picked != null) {
                                      setDialogState(() =>
                                          receiptPhoto = File(picked.path));
                                    }
                                  },
                            icon: const Icon(Icons.photo_library_rounded,
                                size: 16),
                            label: const Text('Galeria',
                                style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Observações (ex: Pix / depósito)',
                    labelStyle: const TextStyle(color: _cyan),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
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
                      final total = double.tryParse(
                              cashCtrl.text.trim().replaceAll(',', '.')) ??
                          0;
                      final transferred = mode == 'CONVERT_TO_ADVANCE'
                          ? 0.0
                          : (double.tryParse(transferredCtrl.text
                                  .trim()
                                  .replaceAll(',', '.')) ??
                              total);
                      if (total <= 0) {
                        _showMsg('Informe o valor em espécie maior que zero.',
                            isError: true);
                        return;
                      }

                      String? sigDataUrl;
                      if (mode == 'CONVERT_TO_ADVANCE' || transferred < total) {
                        final retained = (total - transferred).clamp(0, total);
                        final sigBytes = await FullscreenSignatureScreen.open(
                          context,
                          title: 'Assinatura de Vale em Espécie',
                          instructions:
                              'Confirmo conversão de ${_brl.format(retained)} retido do caixa em Vale descontável no fechamento mensal.',
                        );
                        if (sigBytes == null || sigBytes.isEmpty) {
                          _showMsg('Assinatura obrigatória para converter em Vale.',
                              isError: true);
                          return;
                        }
                        sigDataUrl =
                            'data:image/png;base64,${base64Encode(sigBytes)}';
                      }

                      setDialogState(() => submitting = true);
                      try {
                        String? uploadedReceiptUrl;
                        if (receiptPhoto != null) {
                          uploadedReceiptUrl =
                              await _api.uploadFile(receiptPhoto!.path);
                        }
                        await _api.submitDailyCashRepasse(
                          cashTotal: total,
                          amountTransferred: transferred,
                          mode: mode,
                          receiptUrl: uploadedReceiptUrl,
                          notes: notesCtrl.text.trim(),
                          signatureDataUrl: sigDataUrl,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showMsg('Repasse diário registrado com sucesso!');
                        _load();
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        _showMsg(
                            e.toString().replaceFirst('Exception: ', ''),
                            isError: true);
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.black),
                    )
                  : const Text('Registrar Repasse',
                      style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, int cents, {Color color = Colors.white}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
          Text(
            _brl.format(cents / 100.0),
            style: TextStyle(
                color: color, fontSize: 13.5, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cycle = (_extract?['cycle'] is Map)
        ? Map<String, dynamic>.from(_extract!['cycle'] as Map)
        : null;
    final summary = (_extract?['summary'] is Map)
        ? Map<String, dynamic>.from(_extract!['summary'] as Map)
        : (_extract ?? <String, dynamic>{});

    final commissions = int.tryParse(
            (summary['grossCommissionCents'] ?? summary['commissionsCents'] ?? 0)
                .toString()) ??
        0;
    final baseSalary =
        int.tryParse((summary['baseSalaryCents'] ?? 0).toString()) ?? 0;
    final bonus = int.tryParse(
            (summary['bonusesCents'] ?? summary['bonusCents'] ?? 0).toString()) ??
        0;
    final advances = int.tryParse(
            (summary['openAdvancesCents'] ?? summary['advancesOpenCents'] ?? 0)
                .toString()) ??
        0;
    final extraDed = int.tryParse(
            (summary['signedDeductionsCents'] ??
                    summary['extraDeductionsCents'] ??
                    0)
                .toString()) ??
        0;
    final netPayable = int.tryParse(
            (summary['estimatedNetPayoutCents'] ??
                    summary['netPayableCents'] ??
                    0)
                .toString()) ??
        0;
    final remDebt = int.tryParse(
            (summary['estimatedCarryoverDebtCents'] ??
                    summary['remainingDebtCents'] ??
                    0)
                .toString()) ??
        0;
    final totalPendingSigs =
        _pendingAdvances.length + _pendingAdjustments.length;

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _card,
        foregroundColor: Colors.white,
        title: const Text(
          'Meu Extrato Mensal',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
        ),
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
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: _card,
              border:
                  Border(bottom: BorderSide(color: _cyan.withOpacity(0.25))),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded,
                      color: Colors.white),
                  onPressed: () => _shiftMonth(-1),
                ),
                Expanded(
                  child: Text(
                    (cycle?['labelPtBr'] ?? cycle?['label'])?.toString() ??
                        'Ciclo Mensal Atual',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded,
                      color: Colors.white),
                  onPressed: () => _shiftMonth(1),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _cyan))
                : _error != null
                    ? Center(
                        child: Text(_error!,
                            style: const TextStyle(color: Colors.redAccent)),
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        color: _cyan,
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            if (totalPendingSigs > 0) ...[
                              Container(
                                padding: const EdgeInsets.all(14),
                                margin: const EdgeInsets.only(bottom: 14),
                                decoration: BoxDecoration(
                                  color: _amber.withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                      color: _amber.withOpacity(0.7)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                            Icons.draw_rounded,
                                            color: _amber,
                                            size: 20),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '$totalPendingSigs Pendência(s) para Você Assinar',
                                            style: const TextStyle(
                                              color: _amber,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    ..._pendingAdvances.map((adv) {
                                      final amt = int.tryParse(
                                              (adv['amountCents'] ?? 0)
                                                  .toString()) ??
                                          0;
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(
                                          'Vale: ${_brl.format(amt / 100.0)}',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        subtitle: Text(
                                          (adv['notes'] ?? 'Vale lançado pelo Admin')
                                              .toString(),
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11.5),
                                        ),
                                        trailing: ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: _amber,
                                            foregroundColor: Colors.black,
                                          ),
                                          onPressed: () =>
                                              _signPendingAdvance(adv),
                                          child: const Text('Assinar'),
                                        ),
                                      );
                                    }),
                                    ..._pendingAdjustments.map((adj) {
                                      final amt = int.tryParse(
                                              (adj['amountCents'] ?? 0)
                                                  .toString()) ??
                                          0;
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(
                                          'Desconto / Multa: ${_brl.format(amt / 100.0)}',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        subtitle: Text(
                                          (adj['description'] ?? '').toString(),
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 11.5),
                                        ),
                                        trailing: ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: _amber,
                                            foregroundColor: Colors.black,
                                          ),
                                          onPressed: () =>
                                              _signPendingAdjustment(adj),
                                          child: const Text('Assinar'),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ],

                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: _card,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                    color: _cyan.withOpacity(0.45)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'CONSOLIDADO DO CICLO',
                                    style: TextStyle(
                                      color: _cyan,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _row('Comissões acumuladas', commissions,
                                      color: _green),
                                  if (baseSalary > 0)
                                    _row('Salário base fixo', baseSalary,
                                        color: _green),
                                  if (bonus > 0)
                                    _row('Bônus / Premiações', bonus,
                                        color: _green),
                                  _row('(-) Vales em aberto', advances,
                                      color: _amber),
                                  if (extraDed > 0)
                                    _row('(-) Multas / Descontos extras',
                                        extraDed,
                                        color: _red),
                                  const Divider(
                                      color: Colors.white12, height: 18),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        remDebt > 0
                                            ? 'SALDO DEVEDOR'
                                            : 'PREVISÃO LÍQUIDA A RECEBER',
                                        style: TextStyle(
                                          color: remDebt > 0 ? _red : _green,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12.5,
                                        ),
                                      ),
                                      Text(
                                        _brl.format((remDebt > 0
                                                ? remDebt
                                                : netPayable) /
                                            100.0),
                                        style: TextStyle(
                                          color: remDebt > 0 ? _red : _green,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 19,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _cyan,
                                foregroundColor: Colors.black,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _openCashRepasseDialog,
                              icon: const Icon(Icons.payments_rounded),
                              label: const Text(
                                'Registrar Repasse de Espécie do Dia (100%)',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _cyan,
                                side: BorderSide(color: _cyan.withOpacity(0.5)),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 13),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const TelaArquivoPdfs365d(isAdmin: false),
                                ),
                              ),
                              icon: const Icon(Icons.picture_as_pdf_rounded),
                              label: const Text(
                                'Ver Meus Comprovantes PDF (365 dias)',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
