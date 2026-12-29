import 'package:flutter/material.dart';
import '../modelos/company_features.dart';

/// Resultado devolvido pelo configurador de módulos ao confirmar.
class CompanyFeaturesSelectionResult {
  final String planPreset;
  final Map<String, bool> featureFlags;
  final int enabledCount;

  const CompanyFeaturesSelectionResult({
    required this.planPreset,
    required this.featureFlags,
    required this.enabledCount,
  });
}

/// Cartão compacto para exibir o resumo de módulos dentro dos modais
/// de Criação / Edição de Empresa no SuperAdmin.
class CompanyFeaturesSummaryCard extends StatelessWidget {
  final String planPreset;
  final Map<String, bool> featureFlags;
  final VoidCallback onConfigureTap;

  const CompanyFeaturesSummaryCard({
    super.key,
    required this.planPreset,
    required this.featureFlags,
    required this.onConfigureTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabledCount = featureFlags.values.where((v) => v).length;
    final totalCount = CompanyFeaturesEngine.catalog.length;
    final isSolo = featureFlags['funcionariosEquipes'] != true;
    final presetLabel = CompanyFeaturesEngine.presetLabelPtBr(planPreset);

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0D0714),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune_rounded, color: Color(0xFFA855F7), size: 18),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Módulos e Funcionalidades',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFA855F7).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '$enabledCount/$totalCount',
                  style: const TextStyle(
                    color: Color(0xFFD8B4FE),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _miniTag(presetLabel, const Color(0xFFA855F7)),
              if (isSolo) _miniTag('Modo Vendedor Solo', const Color(0xFF38BDF8)),
              if (featureFlags['rebolo'] != true)
                _miniTag('Sem Rebolo', const Color(0xFF94A3B8)),
              if (featureFlags['boletosAsaas'] != true)
                _miniTag('Sem Boletos', const Color(0xFF94A3B8)),
              if (featureFlags['radarEventosIa'] != true)
                _miniTag('Sem IA', const Color(0xFF94A3B8)),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFA855F7)),
                foregroundColor: const Color(0xFFD8B4FE),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: onConfigureTap,
              icon: const Icon(Icons.toggle_on_rounded, size: 18),
              label: const Text(
                'Personalizar 32 Funções (Liga / Desliga)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniTag(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Abre o configurador completo (BottomSheet 92% da tela) com presets e 32 switches.
Future<CompanyFeaturesSelectionResult?> showCompanyFeaturesConfiguratorSheet(
  BuildContext context, {
  required String companyTitle,
  required String initialPreset,
  required Map<String, bool> initialFlags,
  String confirmButtonLabel = 'Aplicar Configuração',
}) {
  return showModalBottomSheet<CompanyFeaturesSelectionResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CompanyFeaturesConfiguratorSheet(
      companyTitle: companyTitle,
      initialPreset: initialPreset,
      initialFlags: initialFlags,
      confirmButtonLabel: confirmButtonLabel,
    ),
  );
}

class _CompanyFeaturesConfiguratorSheet extends StatefulWidget {
  final String companyTitle;
  final String initialPreset;
  final Map<String, bool> initialFlags;
  final String confirmButtonLabel;

  const _CompanyFeaturesConfiguratorSheet({
    required this.companyTitle,
    required this.initialPreset,
    required this.initialFlags,
    required this.confirmButtonLabel,
  });

  @override
  State<_CompanyFeaturesConfiguratorSheet> createState() =>
      _CompanyFeaturesConfiguratorSheetState();
}

class _CompanyFeaturesConfiguratorSheetState
    extends State<_CompanyFeaturesConfiguratorSheet> {
  late Map<String, bool> _flags;
  late String _preset;
  String _searchQuery = '';
  String? _inlineNotice;
  bool _inlineNoticeIsError = false;

  @override
  void initState() {
    super.initState();
    _flags = {
      for (final def in CompanyFeaturesEngine.catalog)
        def.key: widget.initialFlags[def.key] ?? true,
    };
    _preset = CompanyFeaturesEngine.deducePreset(_flags);
  }

  void _selectPreset(String presetCode) {
    setState(() {
      if (presetCode == 'CUSTOM') {
        _preset = 'CUSTOM';
        _inlineNotice = 'Modo personalizado ativo: ajuste livremente qualquer função abaixo.';
        _inlineNoticeIsError = false;
        return;
      }
      _flags = CompanyFeaturesEngine.applyPreset(presetCode);
      _preset = presetCode;
      _inlineNoticeIsError = false;
      if (presetCode == 'SOLO_SELLER') {
        _inlineNotice =
            'Preset Vendedor Solo aplicado: ficha direta + vendas completas + crediário/Asaas/Serasa, sem equipe, lotes, rebolo, frota ou IA.';
      } else if (presetCode == 'SIMPLE_SALES') {
        _inlineNotice =
            'Preset Vendas Simples aplicado: vendas à vista, não-venda, estorno e agenda em modo solo.';
      } else if (presetCode == 'MONTHLY_COMMISSION') {
        _inlineNotice =
            'Preset Mensal / Fox Fotos aplicado: comissão mensal por ciclo, sem Capas e sem Rebolo (QR do fotógrafo preservado).';
      } else {
        _inlineNotice = 'Plano Completo aplicado: todas as 32 funcionalidades habilitadas.';
      }
    });
  }

  void _toggleFlag(CompanyFeatureDefinition def, bool nextValue) {
    final result = CompanyFeaturesEngine.applyToggle(_flags, def.key, nextValue);
    setState(() {
      if (!result.isValid) {
        _inlineNotice = result.validationError;
        _inlineNoticeIsError = true;
        return;
      }
      _flags = result.flags;
      _preset = result.deducedPreset;
      _inlineNoticeIsError = false;
      if (result.autoChangedKeys.isNotEmpty) {
        final names = result.autoChangedKeys
            .take(3)
            .map((k) => CompanyFeaturesEngine.catalog
                .firstWhere((d) => d.key == k)
                .labelPtBr)
            .join(', ');
        final extra = result.autoChangedKeys.length > 3
            ? ' (+${result.autoChangedKeys.length - 3})'
            : '';
        _inlineNotice = nextValue
            ? 'Pré-requisitos ligados automaticamente: $names$extra.'
            : 'Funções dependentes desligadas automaticamente: $names$extra.';
      } else {
        _inlineNotice = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalCount = CompanyFeaturesEngine.catalog.length;
    final enabledCount = _flags.values.where((v) => v).length;
    final isSolo = _flags['funcionariosEquipes'] != true;
    final query = _searchQuery.trim().toLowerCase();

    const categories = [
      'ESTOQUE_FLUXO',
      'VENDAS_PAGAMENTOS',
      'GESTAO_EQUIPE_IA',
    ];

    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0D0714),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(
            top: BorderSide(color: Color(0xFFA855F7), width: 1.2),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              // Handle + Cabeçalho
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFA855F7).withOpacity(0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.tune_rounded,
                            color: Color(0xFFD8B4FE),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Configuração de Módulos',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                '${widget.companyTitle} · $enabledCount de $totalCount funções ativas',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded, color: Colors.white70),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Seletor de Presets
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _presetChip('FULL', 'Completa (32/32)', Icons.all_inclusive_rounded),
                          const SizedBox(width: 8),
                          _presetChip('MONTHLY_COMMISSION', 'Mensal / Fox', Icons.calendar_month_rounded),
                          const SizedBox(width: 8),
                          _presetChip('SOLO_SELLER', 'Vendedor Solo', Icons.person_pin_rounded),
                          const SizedBox(width: 8),
                          _presetChip('SIMPLE_SALES', 'Vendas Simples', Icons.point_of_sale_rounded),
                          const SizedBox(width: 8),
                          _presetChip('CUSTOM', 'Personalizada', Icons.settings_suggest_rounded),
                        ],
                      ),
                    ),
                    if (isSolo)
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF38BDF8).withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF38BDF8).withOpacity(0.45)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.bolt_rounded, color: Color(0xFF38BDF8), size: 16),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Modo Vendedor Solo ativo: o Admin cadastra fichas diretas e vende direto pelo painel sem precisar de equipe ou lotes.',
                                style: TextStyle(color: Color(0xFFBAE6FD), fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_inlineNotice != null)
                      Container(
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: (_inlineNoticeIsError
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xFFA855F7))
                              .withOpacity(0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (_inlineNoticeIsError
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFFA855F7))
                                .withOpacity(0.55),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              _inlineNoticeIsError
                                  ? Icons.error_outline_rounded
                                  : Icons.info_outline_rounded,
                              color: _inlineNoticeIsError
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(0xFFD8B4FE),
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _inlineNotice!,
                                style: TextStyle(
                                  color: _inlineNoticeIsError
                                      ? const Color(0xFFFECACA)
                                      : const Color(0xFFE9D5FF),
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      onChanged: (v) => setState(() => _searchQuery = v),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF160D24),
                        prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF94A3B8), size: 18),
                        hintText: 'Filtrar função (ex.: rebolo, boleto, frota, IA...)',
                        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12.5),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF2D1B4E)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF2D1B4E)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFA855F7)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const Divider(height: 1, color: Color(0xFF2D1B4E)),

              // Lista das 3 categorias com os 32 switches
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  children: categories.map((cat) {
                    final items = CompanyFeaturesEngine.catalog.where((d) {
                      if (d.category != cat) return false;
                      if (query.isEmpty) return true;
                      return d.labelPtBr.toLowerCase().contains(query) ||
                          d.descriptionPtBr.toLowerCase().contains(query) ||
                          d.key.toLowerCase().contains(query);
                    }).toList();
                    if (items.isEmpty) return const SizedBox.shrink();

                    final activeInCat =
                        items.where((d) => _flags[d.key] == true).length;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF160D24),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF2D1B4E)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    CompanyFeaturesEngine.categoryLabels[cat] ?? cat,
                                    style: const TextStyle(
                                      color: Color(0xFFD8B4FE),
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Text(
                                  '$activeInCat/${items.length} ativas',
                                  style: const TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1, color: Color(0xFF2D1B4E)),
                          ...items.map((def) {
                            final isOn = _flags[def.key] == true;
                            final depHint = !isOn
                                ? CompanyFeaturesEngine.disabledReasonFor(def.key, _flags)
                                : null;

                            return SwitchListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2,
                              ),
                              activeColor: const Color(0xFFA855F7),
                              activeTrackColor: const Color(0xFFA855F7).withOpacity(0.35),
                              inactiveThumbColor: const Color(0xFF64748B),
                              inactiveTrackColor: const Color(0xFF1E293B),
                              title: Text(
                                def.labelPtBr,
                                style: TextStyle(
                                  color: isOn ? Colors.white : const Color(0xFF94A3B8),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    def.descriptionPtBr,
                                    style: const TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 11,
                                    ),
                                  ),
                                  if (depHint != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        '$depHint (ligar ativa automaticamente)',
                                        style: const TextStyle(
                                          color: Color(0xFFFBBF24),
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              value: isOn,
                              onChanged: (val) => _toggleFlag(def, val),
                            );
                          }),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),

              // Rodapé com confirmação
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: const BoxDecoration(
                  color: Color(0xFF160D24),
                  border: Border(top: BorderSide(color: Color(0xFF2D1B4E))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF475569)),
                          foregroundColor: Colors.white70,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFA855F7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                        label: Text(
                          widget.confirmButtonLabel,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop(
                            CompanyFeaturesSelectionResult(
                              planPreset: _preset,
                              featureFlags: Map<String, bool>.from(_flags),
                              enabledCount: enabledCount,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _presetChip(String code, String label, IconData icon) {
    final selected = _preset == code;
    return ChoiceChip(
      avatar: Icon(
        icon,
        size: 15,
        color: selected ? Colors.white : const Color(0xFFD8B4FE),
      ),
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
        color: selected ? const Color(0xFFA855F7) : const Color(0xFF3B2163),
      ),
      onSelected: (_) => _selectPreset(code),
    );
  }
}
