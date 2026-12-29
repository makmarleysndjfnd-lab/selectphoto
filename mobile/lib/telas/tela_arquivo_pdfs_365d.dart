import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import '../servicos/servico_api.dart';

/// Arquivo de PDFs Financeiros (Retenção automática por 365 dias).
/// Suporta filtro por intervalo de datas (Data Inicial -> Data Final), tipo de documento
/// e funcionário (no modo Admin). Permite visualizar/imprimir e compartilhar o PDF real.
class TelaArquivoPdfs365d extends StatefulWidget {
  final bool isAdmin;
  final String? initialStaffUserId;

  const TelaArquivoPdfs365d({
    super.key,
    this.isAdmin = true,
    this.initialStaffUserId,
  });

  @override
  State<TelaArquivoPdfs365d> createState() => _TelaArquivoPdfs365dState();
}

class _TelaArquivoPdfs365dState extends State<TelaArquivoPdfs365d> {
  final ApiService _api = ApiService();
  final DateFormat _ymd = DateFormat('yyyy-MM-dd');
  final DateFormat _brDate = DateFormat('dd/MM/yyyy');
  final DateFormat _brDateTime = DateFormat('dd/MM/yyyy HH:mm');
  final NumberFormat _brl =
      NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$');

  bool _loading = true;
  String? _error;
  String? _downloadingId;

  DateTime _fromDate = DateTime.now().subtract(const Duration(days: 90));
  DateTime _toDate = DateTime.now();
  String _quickRange = '90D'; // TODAY | 30D | 90D | 365D | CUSTOM
  String _docType = 'ALL';
  String _staffFilter = 'ALL';

  List<Map<String, dynamic>> _pdfs = [];
  List<Map<String, dynamic>> _staffOptions = [];

  Color get _bg =>
      widget.isAdmin ? const Color(0xFF0D0714) : const Color(0xFF0F1923);
  Color get _cardBg =>
      widget.isAdmin ? const Color(0xFF160D24) : const Color(0xFF111C2D);
  Color get _accent =>
      widget.isAdmin ? const Color(0xFFA855F7) : const Color(0xFF38BDF8);
  Color get _accentSoft =>
      widget.isAdmin ? const Color(0xFFD8B4FE) : const Color(0xFF90CAF9);

  @override
  void initState() {
    super.initState();
    if (widget.initialStaffUserId != null &&
        widget.initialStaffUserId!.isNotEmpty) {
      _staffFilter = widget.initialStaffUserId!;
    }
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _api.getStoredFinancialPdfs(
        from: _ymd.format(_fromDate),
        to: _ymd.format(_toDate),
        staffUserId: widget.isAdmin ? _staffFilter : null,
        documentType: _docType,
      );

      final seenStaff = <String, String>{};
      for (final item in list) {
        final uid = (item['userId'] ?? item['staffUserId'] ?? '').toString();
        final uname = (item['userName'] ??
                item['staffUserName'] ??
                (item['user'] is Map ? item['user']['name'] : null) ??
                '')
            .toString();
        if (uid.isNotEmpty && uname.isNotEmpty) {
          seenStaff[uid] = uname;
        }
      }
      if (!mounted) return;
      setState(() {
        _pdfs = list;
        if (_staffOptions.isEmpty && seenStaff.isNotEmpty) {
          _staffOptions = seenStaff.entries
              .map((e) => {'id': e.key, 'name': e.value})
              .toList();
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

  void _applyQuickRange(String code) {
    final now = DateTime.now();
    setState(() {
      _quickRange = code;
      _toDate = now;
      switch (code) {
        case 'TODAY':
          _fromDate = now;
          break;
        case '30D':
          _fromDate = now.subtract(const Duration(days: 30));
          break;
        case '365D':
          _fromDate = now.subtract(const Duration(days: 365));
          break;
        case '90D':
        default:
          _fromDate = now.subtract(const Duration(days: 90));
      }
    });
    _load();
  }

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime.now().subtract(const Duration(days: 400)),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: DateTimeRange(start: _fromDate, end: _toDate),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: ColorScheme.dark(
            primary: _accent,
            surface: _cardBg,
            onSurface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() {
      _fromDate = picked.start;
      _toDate = picked.end;
      _quickRange = 'CUSTOM';
    });
    _load();
  }

  Future<void> _openOrSharePdf(
    Map<String, dynamic> item, {
    required bool shareOnly,
  }) async {
    final id = item['id'].toString();
    final filename = (item['fileName'] ?? 'documento_lumora.pdf').toString();
    setState(() => _downloadingId = id);
    try {
      final bytes = await _api.downloadStoredFinancialPdfBytes(id);
      if (!mounted) return;
      setState(() => _downloadingId = null);
      if (shareOnly) {
        await Printing.sharePdf(bytes: bytes, filename: filename);
      } else {
        await Printing.layoutPdf(
          name: filename,
          onLayout: (_) async => bytes,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadingId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Falha ao abrir PDF: ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  String _docTypeLabel(String code) {
    switch (code.toUpperCase()) {
      case 'ADVANCE_RECEIPT':
        return 'Comprovante de Vale';
      case 'MONTHLY_CLOSING':
        return 'Fechamento Mensal';
      case 'OCCURRENCE_DEDUCTION':
        return 'Multa / Desconto Extra';
      case 'DEBT_SETTLEMENT':
        return 'Quitação de Débito';
      default:
        return code;
    }
  }

  IconData _docTypeIcon(String code) {
    switch (code.toUpperCase()) {
      case 'ADVANCE_RECEIPT':
        return Icons.payments_rounded;
      case 'MONTHLY_CLOSING':
        return Icons.calendar_month_rounded;
      case 'OCCURRENCE_DEDUCTION':
        return Icons.gavel_rounded;
      case 'DEBT_SETTLEMENT':
        return Icons.check_circle_outline_rounded;
      default:
        return Icons.picture_as_pdf_rounded;
    }
  }

  Color _docTypeColor(String code) {
    switch (code.toUpperCase()) {
      case 'ADVANCE_RECEIPT':
        return const Color(0xFFF59E0B);
      case 'MONTHLY_CLOSING':
        return const Color(0xFF10B981);
      case 'OCCURRENCE_DEDUCTION':
        return const Color(0xFFEF4444);
      case 'DEBT_SETTLEMENT':
        return const Color(0xFF38BDF8);
      default:
        return _accentSoft;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _cardBg,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.isAdmin
                  ? 'Arquivo de PDFs (365 dias)'
                  : 'Meus Comprovantes PDF',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const Text(
              'Retenção automática de 365 dias com autoexclusão',
              style: TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.date_range_rounded),
            tooltip: 'Escolher período',
            onPressed: _pickDateRange,
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      body: Column(
        children: [
          // Barra de Filtros por Data + Tipo + Funcionário
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            decoration: BoxDecoration(
              color: _cardBg,
              border: Border(
                bottom: BorderSide(color: _accent.withOpacity(0.25)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _rangeChip('TODAY', 'Hoje'),
                      const SizedBox(width: 6),
                      _rangeChip('30D', '30 dias'),
                      const SizedBox(width: 6),
                      _rangeChip('90D', '90 dias'),
                      const SizedBox(width: 6),
                      _rangeChip('365D', '365 dias'),
                      const SizedBox(width: 6),
                      ActionChip(
                        backgroundColor: _quickRange == 'CUSTOM'
                            ? _accent
                            : _bg,
                        side: BorderSide(color: _accent.withOpacity(0.5)),
                        avatar: const Icon(Icons.calendar_today_rounded,
                            size: 14, color: Colors.white),
                        label: Text(
                          '${_brDate.format(_fromDate)} → ${_brDate.format(_toDate)}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 11.5),
                        ),
                        onPressed: _pickDateRange,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _docType,
                        dropdownColor: _cardBg,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          labelText: 'Tipo de Documento',
                          labelStyle:
                              TextStyle(color: _accentSoft, fontSize: 11),
                          isDense: true,
                          filled: true,
                          fillColor: _bg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'ALL', child: Text('Todos os Tipos')),
                          DropdownMenuItem(
                              value: 'ADVANCE_RECEIPT',
                              child: Text('Comprovante de Vale')),
                          DropdownMenuItem(
                              value: 'OCCURRENCE_DEDUCTION',
                              child: Text('Multa / Desconto Extra')),
                          DropdownMenuItem(
                              value: 'MONTHLY_CLOSING',
                              child: Text('Fechamento Mensal')),
                          DropdownMenuItem(
                              value: 'DEBT_SETTLEMENT',
                              child: Text('Quitação de Débito')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => _docType = v);
                            _load();
                          }
                        },
                      ),
                    ),
                    if (widget.isAdmin && _staffOptions.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _staffOptions.any((s) => s['id'] == _staffFilter)
                              ? _staffFilter
                              : 'ALL',
                          dropdownColor: _cardBg,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12),
                          decoration: InputDecoration(
                            labelText: 'Funcionário',
                            labelStyle:
                                TextStyle(color: _accentSoft, fontSize: 11),
                            isDense: true,
                            filled: true,
                            fillColor: _bg,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          items: [
                            const DropdownMenuItem(
                                value: 'ALL', child: Text('Todos')),
                            ..._staffOptions.map(
                              (s) => DropdownMenuItem(
                                value: s['id'].toString(),
                                child: Text(
                                  s['name'].toString(),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _staffFilter = v);
                              _load();
                            }
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          // Lista de PDFs
          Expanded(
            child: _loading
                ? Center(child: CircularProgressIndicator(color: _accent))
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
                    : _pdfs.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.picture_as_pdf_outlined,
                                      color: _accentSoft.withOpacity(0.5),
                                      size: 48),
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Nenhum PDF encontrado neste período.',
                                    style: TextStyle(
                                        color: Colors.white70, fontSize: 14),
                                  ),
                                  const SizedBox(height: 6),
                                  const Text(
                                    'Todos os vales assinados, multas/descontos assinados e fechamentos mensais geram PDFs automáticos mantidos por 365 dias.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.white38, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            onRefresh: _load,
                            color: _accent,
                            child: ListView.builder(
                              padding: const EdgeInsets.all(14),
                              itemCount: _pdfs.length,
                              itemBuilder: (_, i) => _buildPdfCard(_pdfs[i]),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _rangeChip(String code, String label) {
    final selected = _quickRange == code;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: _accent,
      backgroundColor: _bg,
      labelStyle: TextStyle(
        color: selected ? Colors.white : Colors.white70,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(color: selected ? _accent : Colors.white12),
      onSelected: (_) => _applyQuickRange(code),
    );
  }

  Widget _buildPdfCard(Map<String, dynamic> item) {
    final id = item['id'].toString();
    final isDownloading = _downloadingId == id;
    final docType = (item['documentType'] ?? '').toString();
    final title = (item['title'] ?? _docTypeLabel(docType)).toString();
    final staffName = (item['userName'] ??
            item['staffUserName'] ??
            (item['user'] is Map ? item['user']['name'] : null) ??
            '')
        .toString();
    final amountCents = int.tryParse((item['amountCents'] ?? '').toString());
    final createdAt = DateTime.tryParse((item['createdAt'] ?? '').toString());
    final expiresAt = DateTime.tryParse((item['expiresAt'] ?? '').toString());
    final daysRemaining = expiresAt != null
        ? expiresAt.difference(DateTime.now()).inDays.clamp(0, 365)
        : 365;
    final color = _docTypeColor(docType);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(_docTypeIcon(docType), color: color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      '${_docTypeLabel(docType)}${staffName.isNotEmpty ? ' • $staffName' : ''}',
                      style: TextStyle(color: color, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              if (amountCents != null)
                Text(
                  _brl.format(amountCents / 100.0),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (createdAt != null)
                Text(
                  _brDateTime.format(createdAt.toLocal()),
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Expira em ${daysRemaining}d',
                  style: const TextStyle(color: Colors.white54, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: isDownloading
                      ? null
                      : () => _openOrSharePdf(item, shareOnly: false),
                  icon: isDownloading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.picture_as_pdf_rounded, size: 16),
                  label: const Text('Abrir / Imprimir',
                      style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _accentSoft,
                  side: BorderSide(color: _accent.withOpacity(0.5)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: isDownloading
                    ? null
                    : () => _openOrSharePdf(item, shareOnly: true),
                icon: const Icon(Icons.share_rounded, size: 16),
                label:
                    const Text('Compartilhar', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
