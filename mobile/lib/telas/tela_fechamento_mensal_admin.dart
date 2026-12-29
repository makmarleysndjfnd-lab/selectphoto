import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../servicos/servico_api.dart';
import '../widgets/authenticated_image.dart';
import '../widgets/fullscreen_signature_screen.dart';
import 'tela_arquivo_pdfs_365d.dart';
import 'tela_liberacoes_pin_admin.dart';

/// Fechamento Mensal por Ciclo Editável (Modelo Fox Fotos e configurável em qualquer empresa).
/// Consolida Comissões (+ Salário Base se habilitado + Bônus) − Vales − Multas/Descontos Extras
/// com assinatura digital obrigatória para descontos extras, quitação de saldo devedor
/// e geração automática de PDFs armazenados por 365 dias.
class TelaFechamentoMensalAdmin extends StatefulWidget {
  const TelaFechamentoMensalAdmin({super.key});

  @override
  State<TelaFechamentoMensalAdmin> createState() =>
      _TelaFechamentoMensalAdminState();
}

class _TelaFechamentoMensalAdminState extends State<TelaFechamentoMensalAdmin> {
  static const _bg = Color(0xFF0D0714);
  static const _cardBg = Color(0xFF160D24);
  static const _accent = Color(0xFFA855F7);
  static const _accentSoft = Color(0xFFD8B4FE);
  static const _green = Color(0xFF10B981);
  static const _red = Color(0xFFEF4444);
  static const _amber = Color(0xFFF59E0B);

  final ApiService _api = ApiService();
  final NumberFormat _brl =
      NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');
  final DateFormat _ymd = DateFormat('yyyy-MM-dd');

  bool _loading = true;
  String? _error;
  String? _activeCycleKey;
  Map<String, dynamic>? _overview;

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
      final data = await _api.getMonthlyClosingOverview(
        cycleKey: _activeCycleKey,
      );
      if (!mounted) return;
      setState(() {
        _overview = data;
        if (data['cycle'] is Map && data['cycle']['cycleKey'] != null) {
          _activeCycleKey = data['cycle']['cycleKey'].toString();
        }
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

  void _shiftMonth(int deltaMonths) {
    final curStart = (_overview?['cycle'] is Map)
        ? DateTime.tryParse((_overview!['cycle']['startYmd'] ?? '').toString())
        : null;
    final base = curStart ?? DateTime.now();
    final nextStart = DateTime(base.year, base.month + deltaMonths, base.day);
    final cycleDay = int.tryParse(
          (_overview?['closingCycleDay'] ?? 1).toString(),
        ) ??
        1;
    final DateTime nextEnd;
    if (cycleDay == 0 || cycleDay == 1) {
      final lastDay = DateTime(nextStart.year, nextStart.month + 1, 0).day;
      nextEnd = DateTime(nextStart.year, nextStart.month, lastDay);
      final s = DateTime(nextStart.year, nextStart.month, 1);
      _activeCycleKey = '${_ymd.format(s)}_${_ymd.format(nextEnd)}';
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

  Future<void> _openProofPhotoViewer(String url, String subtitle) async {
    await showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: _bg,
        insetPadding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              backgroundColor: _cardBg,
              foregroundColor: Colors.white,
              automaticallyImplyLeading: false,
              title: Text(
                subtitle,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            Flexible(
              child: InteractiveViewer(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: AuthenticatedImage(
                    url: url,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _reviewCashProof(
    Map<String, dynamic> proof, {
    required bool approve,
  }) async {
    String? rejectReason;
    if (!approve) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _cardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: _red.withOpacity(0.5)),
          ),
          title: const Text(
            'Rejeitar Comprovante de Repasse',
            style: TextStyle(color: Colors.white, fontSize: 15.5),
          ),
          content: TextField(
            controller: ctrl,
            maxLines: 2,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              labelText: 'Motivo da rejeição (opcional)',
              hintText: 'Ex: Valor divergente ou foto ilegível',
              labelStyle: const TextStyle(color: _accentSoft),
              hintStyle: const TextStyle(color: Colors.white30),
              filled: true,
              fillColor: _bg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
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
              child: const Text('Rejeitar'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      rejectReason = ctrl.text.trim();
    }

    try {
      await _api.reviewDailyCashRepasse(
        proof['id'].toString(),
        status: approve ? 'APPROVED' : 'REJECTED',
        reviewNote: rejectReason,
      );
      _showMsg(approve
          ? 'Comprovante de repasse aprovado!'
          : 'Comprovante de repasse rejeitado.');
      await _load();
    } catch (e) {
      _showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _openAddAdjustmentModal(Map<String, dynamic> staff) async {
    final userObj = staff['user'] is Map
        ? Map<String, dynamic>.from(staff['user'] as Map)
        : staff;
    final staffId = (userObj['id'] ?? staff['userId'] ?? '').toString();
    final staffName = (userObj['name'] ?? staff['name'] ?? 'Funcionário').toString();

    String type = 'DEDUCTION'; // DEDUCTION | BONUS
    String category = 'TRAFFIC_FINE';
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    bool collectSignatureNow = false;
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
              const Icon(Icons.gavel_rounded, color: _amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Lançar Multa / Desconto ou Bônus — $staffName',
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  value: type,
                  dropdownColor: _cardBg,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: 'Tipo de Lançamento',
                    labelStyle: const TextStyle(color: _accentSoft),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'DEDUCTION',
                      child: Text('Desconto Extra (Exige Assinatura)'),
                    ),
                    DropdownMenuItem(
                      value: 'BONUS',
                      child: Text('Bônus / Premiação (Soma)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        type = v;
                        category = v == 'BONUS' ? 'OTHER_BONUS' : 'TRAFFIC_FINE';
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                if (type == 'DEDUCTION') ...[
                  DropdownButtonFormField<String>(
                    value: category,
                    dropdownColor: _cardBg,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Categoria do Desconto',
                      labelStyle: const TextStyle(color: _accentSoft),
                      filled: true,
                      fillColor: _bg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'TRAFFIC_FINE',
                          child: Text('Multa de Trânsito')),
                      DropdownMenuItem(
                          value: 'VEHICLE_DAMAGE',
                          child: Text('Avaria de Veículo / Equipamento')),
                      DropdownMenuItem(
                          value: 'EQUIPMENT_LOSS',
                          child: Text('Extravio / Falta Caixa')),
                      DropdownMenuItem(
                          value: 'OTHER_DEDUCTION',
                          child: Text('Outro Desconto')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => category = v);
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Valor (R\$) *',
                    hintText: 'Ex: 195.23',
                    labelStyle: const TextStyle(color: _accentSoft),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Descrição detalhada *',
                    hintText: 'Ex: Auto de infração DETRAN placa ABC-1234',
                    labelStyle: const TextStyle(color: _accentSoft),
                    filled: true,
                    fillColor: _bg,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                if (type == 'DEDUCTION') ...[
                  const SizedBox(height: 10),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: _accent,
                    title: const Text(
                      'Coletar assinatura presencial agora',
                      style: TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                    subtitle: Text(
                      collectSignatureNow
                          ? 'Abre tela cheia para o funcionário assinar aqui e já gera o PDF.'
                          : 'Envia pendência para o funcionário assinar no próprio aplicativo.',
                      style: const TextStyle(
                          color: Color(0xFF94A3B8), fontSize: 11),
                    ),
                    value: collectSignatureNow,
                    onChanged: (v) =>
                        setDialogState(() => collectSignatureNow = v),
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
                backgroundColor: type == 'DEDUCTION' ? _amber : _green,
                foregroundColor: Colors.black,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      final amount = double.tryParse(
                              amountCtrl.text.trim().replaceAll(',', '.')) ??
                          0;
                      final desc = descCtrl.text.trim();
                      if (amount <= 0) {
                        _showMsg('Informe um valor maior que zero.',
                            isError: true);
                        return;
                      }
                      if (desc.length < 3) {
                        _showMsg('Informe uma descrição (mín. 3 caracteres).',
                            isError: true);
                        return;
                      }

                      String? sigDataUrl;
                      if (type == 'DEDUCTION' && collectSignatureNow) {
                        final sigBytes = await FullscreenSignatureScreen.open(
                          context,
                          title: 'Assinatura — $staffName',
                          instructions:
                              'Confirmo ciência do desconto de ${_brl.format(amount)} ($desc) no fechamento mensal.',
                        );
                        if (sigBytes == null || sigBytes.isEmpty) {
                          _showMsg('Assinatura presencial cancelada.',
                              isError: true);
                          return;
                        }
                        sigDataUrl =
                            'data:image/png;base64,${base64Encode(sigBytes)}';
                      }

                      setDialogState(() => submitting = true);
                      try {
                        await _api.createMonthlyAdjustment(
                          staffUserId: staffId,
                          type: type,
                          category: category,
                          amount: amount,
                          description: desc,
                          cycleKey: _activeCycleKey,
                          signatureDataUrl: sigDataUrl,
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showMsg(type == 'BONUS'
                            ? 'Bônus lançado no ciclo!'
                            : (sigDataUrl != null
                                ? 'Desconto lançado, assinado e PDF salvo por 365 dias!'
                                : 'Desconto lançado! Enviado para assinatura do funcionário no app.'));
                        await _load();
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        _showMsg(
                          e.toString().replaceFirst('Exception: ', ''),
                          isError: true,
                        );
                      }
                    },
              child: Text(
                type == 'DEDUCTION'
                    ? (collectSignatureNow
                        ? 'Assinar e Lançar'
                        : 'Enviar p/ Assinatura')
                    : 'Lançar Bônus',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCloseCycleModal(Map<String, dynamic> staff) async {
    final userObj = staff['user'] is Map
        ? Map<String, dynamic>.from(staff['user'] as Map)
        : staff;
    final staffId = (userObj['id'] ?? staff['userId'] ?? '').toString();
    final staffName = (userObj['name'] ?? staff['name'] ?? 'Funcionário').toString();
    final netPayableCents = int.tryParse(
            (staff['estimatedNetPayoutCents'] ?? staff['netPayableCents'] ?? 0)
                .toString()) ??
        0;
    final remainingDebtCents = int.tryParse(
            (staff['estimatedCarryoverDebtCents'] ??
                    staff['remainingDebtCents'] ??
                    0)
                .toString()) ??
        0;

    String paymentMethod = netPayableCents > 0 ? 'PIX' : 'NONE';
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    bool submitting = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: _cardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: _green.withOpacity(0.55)),
          ),
          title: Text(
            'Encerrar Ciclo — $staffName',
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: remainingDebtCents > 0 ? _red : _green,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        remainingDebtCents > 0
                            ? 'Saldo Devedor que permanecerá em aberto: ${_brl.format(remainingDebtCents / 100.0)}'
                            : 'Valor Líquido a Pagar: ${_brl.format(netPayableCents / 100.0)}',
                        style: TextStyle(
                          color: remainingDebtCents > 0 ? _red : _green,
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Ao encerrar, o PDF oficial do fechamento será gerado e armazenado automaticamente por 365 dias.',
                        style: TextStyle(color: Colors.white60, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (netPayableCents > 0) ...[
                  DropdownButtonFormField<String>(
                    value: paymentMethod,
                    dropdownColor: _cardBg,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Meio de Pagamento da Comissão',
                      labelStyle: const TextStyle(color: _accentSoft),
                      filled: true,
                      fillColor: _bg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                      DropdownMenuItem(
                          value: 'BANK_ACCOUNT',
                          child: Text('Transferência / Conta Bancária')),
                      DropdownMenuItem(
                          value: 'CASH', child: Text('Dinheiro em Espécie')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => paymentMethod = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: refCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Chave Pix / Banco / Comprovante (opcional)',
                      labelStyle: const TextStyle(color: _accentSoft),
                      filled: true,
                      fillColor: _bg,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Observações do fechamento (opcional)',
                    labelStyle: const TextStyle(color: _accentSoft),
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
                  style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
              ),
              onPressed: submitting
                  ? null
                  : () async {
                      setDialogState(() => submitting = true);
                      try {
                        await _api.closeMonthlyStaffCycle(
                          staffUserId: staffId,
                          cycleKey: _activeCycleKey,
                          paymentMethod: paymentMethod,
                          paymentReference: refCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showMsg(
                            'Fechamento mensal concluído e PDF arquivado por 365 dias!');
                        await _load();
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
                  : const Text('Confirmar Fechamento'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSettleDebtModal(Map<String, dynamic> staff) async {
    final userObj = staff['user'] is Map
        ? Map<String, dynamic>.from(staff['user'] as Map)
        : staff;
    final staffId = (userObj['id'] ?? staff['userId'] ?? '').toString();
    final staffName = (userObj['name'] ?? staff['name'] ?? 'Funcionário').toString();
    final debtCents = int.tryParse(
            (staff['estimatedCarryoverDebtCents'] ??
                    staff['remainingDebtCents'] ??
                    0)
                .toString()) ??
        0;
    final valCtrl = TextEditingController(
      text: (debtCents / 100.0).toStringAsFixed(2),
    );
    final descCtrl = TextEditingController(
      text: 'Abatimento / quitação de saldo devedor de vales',
    );
    String method = 'PIX';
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
          title: Text(
            'Abater / Zerar Débito — $staffName',
            style: const TextStyle(color: Colors.white, fontSize: 15.5),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Saldo devedor atual: ${_brl.format(debtCents / 100.0)}',
                style: const TextStyle(
                    color: _red, fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: valCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Valor a Abater (R\$) *',
                  labelStyle: const TextStyle(color: _accentSoft),
                  filled: true,
                  fillColor: _bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: method,
                dropdownColor: _cardBg,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Forma de Pagamento',
                  labelStyle: const TextStyle(color: _accentSoft),
                  filled: true,
                  fillColor: _bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                items: const [
                  DropdownMenuItem(value: 'PIX', child: Text('Pix')),
                  DropdownMenuItem(value: 'CASH', child: Text('Dinheiro')),
                  DropdownMenuItem(
                      value: 'ACCOUNT', child: Text('Conta Bancária')),
                ],
                onChanged: (v) {
                  if (v != null) setDialogState(() => method = v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                decoration: InputDecoration(
                  labelText: 'Descrição',
                  labelStyle: const TextStyle(color: _accentSoft),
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
                      final amount = double.tryParse(
                              valCtrl.text.trim().replaceAll(',', '.')) ??
                          0;
                      if (amount <= 0) {
                        _showMsg('Informe valor maior que zero.',
                            isError: true);
                        return;
                      }
                      setDialogState(() => submitting = true);
                      try {
                        await _api.settleAdvance(
                          userId: staffId,
                          amountCents: (amount * 100).round(),
                          category: 'SETTLEMENT',
                          notes: '[$method] ${descCtrl.text.trim()}',
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _showMsg('Abatimento registrado com sucesso!');
                        await _load();
                      } catch (e) {
                        setDialogState(() => submitting = false);
                        _showMsg(
                          e.toString().replaceFirst('Exception: ', ''),
                          isError: true,
                        );
                      }
                    },
              child: const Text('Confirmar Abatimento'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricRow(String label, int cents, {Color color = Colors.white}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
          Text(
            _brl.format(cents / 100.0),
            style: TextStyle(
              color: color,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStaffCard(Map<String, dynamic> staff) {
    final userObj = staff['user'] is Map
        ? Map<String, dynamic>.from(staff['user'] as Map)
        : staff;
    final staffUserId = (userObj['id'] ?? staff['userId'] ?? '').toString();
    final name = (userObj['name'] ?? staff['name'] ?? 'Funcionário').toString();
    final role = (userObj['role'] ?? staff['role'] ?? '').toString();
    final isClosed = staff['isClosed'] == true;
    final commissionsCents = int.tryParse(
            (staff['grossCommissionCents'] ?? staff['commissionsCents'] ?? 0)
                .toString()) ??
        0;
    final baseSalaryCents =
        int.tryParse((staff['baseSalaryCents'] ?? 0).toString()) ?? 0;
    final bonusCents =
        int.tryParse((staff['bonusesCents'] ?? staff['bonusCents'] ?? 0).toString()) ??
            0;
    final advancesCents = int.tryParse(
            (staff['openAdvancesCents'] ?? staff['advancesOpenCents'] ?? 0)
                .toString()) ??
        0;
    final extraDeductionsCents = int.tryParse(
            (staff['signedDeductionsCents'] ?? staff['extraDeductionsCents'] ?? 0)
                .toString()) ??
        0;
    final netPayableCents = int.tryParse(
            (staff['estimatedNetPayoutCents'] ?? staff['netPayableCents'] ?? 0)
                .toString()) ??
        0;
    final remainingDebtCents = int.tryParse(
            (staff['estimatedCarryoverDebtCents'] ??
                    staff['remainingDebtCents'] ??
                    0)
                .toString()) ??
        0;
    final unsignedCount =
        int.tryParse((staff['unsignedDeductionsCount'] ?? 0).toString()) ?? 0;
    final pendingApprovalsCount = int.tryParse(
            (staff['pendingAdminApprovalAdvancesCount'] ??
                    staff['pendingAdvanceApprovalsCount'] ??
                    0)
                .toString()) ??
        0;
    final salesCount = int.tryParse((staff['salesCount'] ?? 0).toString()) ?? 0;
    final adjustments = (staff['adjustments'] as List?) ?? [];
    final cashConference = staff['cashConference'] is Map
        ? Map<String, dynamic>.from(staff['cashConference'] as Map)
        : null;
    final cashProofs = (cashConference?['proofs'] as List?) ?? [];

    final isBlocked = unsignedCount > 0 || pendingApprovalsCount > 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isClosed
              ? _green.withOpacity(0.55)
              : (isBlocked
                  ? _amber.withOpacity(0.6)
                  : _accent.withOpacity(0.35)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: _accent.withOpacity(0.2),
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                  style: const TextStyle(
                      color: _accentSoft, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '$role • $salesCount venda(s) no ciclo',
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 11),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (isClosed ? _green : _accent).withOpacity(0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isClosed ? 'FECHADO ✓' : 'EM ABERTO',
                  style: TextStyle(
                    color: isClosed ? _green : _accentSoft,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const Divider(color: Colors.white12, height: 18),
          _metricRow('Comissões no ciclo', commissionsCents, color: _green),
          if (baseSalaryCents > 0)
            _metricRow('Salário base fixo', baseSalaryCents, color: _green),
          if (bonusCents > 0)
            _metricRow('Bônus / Premiações', bonusCents, color: _green),
          _metricRow('(-) Vales em aberto', advancesCents,
              color: advancesCents > 0 ? _amber : Colors.white54),
          if (extraDeductionsCents > 0)
            _metricRow('(-) Multas / Descontos extras', extraDeductionsCents,
                color: _red),
          const Divider(color: Colors.white12, height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                remainingDebtCents > 0
                    ? 'SALDO DEVEDOR (EM ABERTO)'
                    : 'LÍQUIDO A PAGAR',
                style: TextStyle(
                  color: remainingDebtCents > 0 ? _red : _green,
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                _brl.format((remainingDebtCents > 0
                        ? remainingDebtCents
                        : netPayableCents) /
                    100.0),
                style: TextStyle(
                  color: remainingDebtCents > 0 ? _red : _green,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),

          if (adjustments.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Ocorrências / Ajustes do Ciclo:',
              style: TextStyle(
                  color: _accentSoft, fontSize: 11.5, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            ...adjustments.map((adj) {
              final aMap = Map<String, dynamic>.from(adj as Map);
              final isDed = (aMap['type'] ?? '') == 'DEDUCTION';
              final signed = (aMap['status'] ?? '').toString() == 'SIGNED' ||
                  aMap['signedAt'] != null;
              final amt = int.tryParse((aMap['amountCents'] ?? 0).toString()) ?? 0;
              return Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _bg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDed && !signed
                        ? _amber.withOpacity(0.55)
                        : Colors.white10,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isDed
                          ? (signed
                              ? Icons.verified_rounded
                              : Icons.pending_actions_rounded)
                          : Icons.star_rounded,
                      size: 16,
                      color: isDed ? (signed ? _green : _amber) : _green,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${aMap['description'] ?? ''}',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12),
                          ),
                          Text(
                            isDed
                                ? (signed
                                    ? 'Assinado digitalmente ✓'
                                    : 'Aguardando assinatura do funcionário ⚠')
                                : 'Bônus',
                            style: TextStyle(
                              color: isDed
                                  ? (signed ? _green : _amber)
                                  : _green,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${isDed ? '-' : '+'}${_brl.format(amt / 100.0)}',
                      style: TextStyle(
                        color: isDed ? _red : _green,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    if (!isClosed)
                      IconButton(
                        icon: const Icon(Icons.delete_outline,
                            size: 16, color: Colors.white38),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 28, minHeight: 28),
                        onPressed: () async {
                          try {
                            await _api
                                .deleteMonthlyAdjustment(aMap['id'].toString());
                            _showMsg('Lançamento removido.');
                            _load();
                          } catch (e) {
                            _showMsg(
                                e.toString().replaceFirst('Exception: ', ''),
                                isError: true);
                          }
                        },
                      ),
                  ],
                ),
              );
            }),
          ],

          if (cashProofs.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Comprovantes de Repasse em Espécie (100%):',
              style: TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            ...cashProofs.map((rawProof) {
              final pr = Map<String, dynamic>.from(rawProof as Map);
              final prStatus =
                  (pr['status'] ?? 'PENDING_REVIEW').toString().toUpperCase();
              final isPending = prStatus == 'PENDING_REVIEW' || prStatus == 'PENDING';
              final isApproved = prStatus == 'APPROVED';
              final statusColor = isApproved
                  ? _green
                  : (isPending ? _amber : _red);
              final statusLabel = isApproved
                  ? 'APROVADO'
                  : (isPending ? 'PENDENTE' : 'REJEITADO');
              final transferredCents =
                  int.tryParse((pr['transferredCents'] ?? 0).toString()) ?? 0;
              final retainedCents =
                  int.tryParse((pr['retainedAsAdvanceCents'] ?? 0).toString()) ?? 0;
              final refDate = (pr['referenceDate'] ?? '').toString();
              final receiptUrl = (pr['receiptUrl'] ?? '').toString().trim();
              final prNotes = (pr['notes'] ?? '').toString().trim();

              return Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isPending
                        ? _amber.withOpacity(0.55)
                        : Colors.white12,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.payments_rounded,
                            size: 16, color: statusColor),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Dia $refDate • Repasse: ${_brl.format(transferredCents / 100.0)}${retainedCents > 0 ? ' · Vale: ${_brl.format(retainedCents / 100.0)}' : ''}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: statusColor.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              color: statusColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (prNotes.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          prNotes,
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 11),
                        ),
                      ),
                    if (receiptUrl.isNotEmpty || isPending) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (receiptUrl.isNotEmpty)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF38BDF8),
                                side: BorderSide(
                                    color: const Color(0xFF38BDF8)
                                        .withOpacity(0.5)),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _openProofPhotoViewer(
                                receiptUrl,
                                'Comprovante $refDate • $name',
                              ),
                              icon: const Icon(Icons.image_rounded, size: 15),
                              label: const Text('Ver Foto',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          if (isPending) ...[
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _green,
                                foregroundColor: Colors.white,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () =>
                                  _reviewCashProof(pr, approve: true),
                              icon: const Icon(Icons.check_rounded, size: 15),
                              label: const Text('Aprovar',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _red,
                                side: BorderSide(color: _red.withOpacity(0.6)),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () =>
                                  _reviewCashProof(pr, approve: false),
                              icon: const Icon(Icons.close_rounded, size: 15),
                              label: const Text('Rejeitar',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],

          if (isBlocked && !isClosed) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _amber.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _amber.withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: _amber, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      unsignedCount > 0
                          ? 'Bloqueado p/ fechar: $unsignedCount multa(s)/desconto(s) aguardando assinatura do funcionário.'
                          : 'Bloqueado p/ fechar: $pendingApprovalsCount solicitação(ões) de vale aguardando aprovação.',
                      style: const TextStyle(color: _amber, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isClosed)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _amber,
                    side: BorderSide(color: _amber.withOpacity(0.6)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () => _openAddAdjustmentModal(staff),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 16),
                  label: const Text('Multa / Desconto / Bônus',
                      style: TextStyle(fontSize: 12)),
                ),
              if (!isClosed)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isBlocked ? Colors.white12 : _green,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed:
                      isBlocked ? null : () => _openCloseCycleModal(staff),
                  icon: const Icon(Icons.lock_clock_rounded, size: 16),
                  label: const Text('Encerrar Ciclo',
                      style: TextStyle(fontSize: 12)),
                ),
              if (remainingDebtCents > 0)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _accentSoft,
                    side: BorderSide(color: _accent.withOpacity(0.6)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () => _openSettleDebtModal(staff),
                  icon: const Icon(Icons.payments_outlined, size: 16),
                  label: const Text('Abater / Zerar Débito',
                      style: TextStyle(fontSize: 12)),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: Colors.white24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TelaArquivoPdfs365d(
                        isAdmin: true,
                        initialStaffUserId: staffUserId,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
                label: const Text('PDFs', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cycle = (_overview?['cycle'] is Map)
        ? Map<String, dynamic>.from(_overview!['cycle'] as Map)
        : null;
    final staffList =
        (_overview?['employees'] as List?) ?? (_overview?['staff'] as List?) ?? [];

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _cardBg,
        foregroundColor: Colors.white,
        title: const Text(
          'Fechamento Mensal por Ciclo',
          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.vpn_key_rounded, color: _accentSoft),
            tooltip: 'Liberações & PINs de Preço',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TelaLiberacoesPinAdmin()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf_rounded, color: _accentSoft),
            tooltip: 'Arquivo de PDFs (365 dias)',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const TelaArquivoPdfs365d(isAdmin: true),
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
          // Navegador de Ciclo Mensal
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _cardBg,
              border: Border(
                bottom: BorderSide(color: _accent.withOpacity(0.3)),
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded,
                      color: Colors.white),
                  onPressed: () => _shiftMonth(-1),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        (cycle?['labelPtBr'] ?? cycle?['label'])?.toString() ??
                            'Ciclo Mensal Atual',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      if (cycle?['closingCycleDay'] != null)
                        Text(
                          cycle!['closingCycleDay'] == 0
                              ? 'Corte: Último dia do mês'
                              : 'Corte configurado: Dia ${cycle['closingCycleDay']}',
                          style: const TextStyle(
                              color: _accentSoft, fontSize: 11),
                        ),
                    ],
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
                ? const Center(child: CircularProgressIndicator(color: _accent))
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!,
                                style:
                                    const TextStyle(color: Colors.redAccent)),
                            const SizedBox(height: 10),
                            ElevatedButton(
                                onPressed: _load,
                                child: const Text('Recarregar')),
                          ],
                        ),
                      )
                    : staffList.isEmpty
                        ? const Center(
                            child: Text(
                              'Nenhum funcionário encontrado para fechamento neste ciclo.',
                              style: TextStyle(color: Colors.white60),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            color: _accent,
                            child: ListView.builder(
                              padding: const EdgeInsets.all(14),
                              itemCount: staffList.length,
                              itemBuilder: (_, i) => _buildStaffCard(
                                Map<String, dynamic>.from(staffList[i] as Map),
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
