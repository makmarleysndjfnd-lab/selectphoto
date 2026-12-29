import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../servicos/servico_api.dart';
import '../modelos/company_features.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';
import '../widgets/company_features_selector.dart';
import 'painel_proprietario_integracoes.dart';
import 'painel_proprietario_faturamento.dart';
import 'painel_proprietario_suporte.dart';
import 'painel_admin.dart';
import 'tela_config_busca_eventos_ia.dart';
import 'tela_config_operacional_empresa.dart';
import 'tela_login.dart';

class PainelProprietarioEmpresas extends StatefulWidget {
  const PainelProprietarioEmpresas({super.key});

  @override
  State<PainelProprietarioEmpresas> createState() => _PainelProprietarioEmpresasState();
}

class _PainelProprietarioEmpresasState extends State<PainelProprietarioEmpresas> {
  final ApiService _api = ApiService();

  bool _carregando = false;

  List<Map<String, dynamic>> _empresas = [];
  List<Map<String, dynamic>> _logsAuditoria = [];
  Map<String, dynamic>? _perfilProprietario;

  String _filtroClassificacao = 'OPERATIONAL'; // 'OPERATIONAL', 'TEST_DEMO', 'ALL'
  String _filtroStatus = 'ALL';
  bool _ocultarTestesAuditoria = true;
  final TextEditingController _buscaController = TextEditingController();

  final DateFormat _dateFormat = DateFormat('dd/MM/yyyy');
  final DateFormat _dateTimeFormat = DateFormat('dd/MM/yyyy HH:mm');

  @override
  void initState() {
    super.initState();
    _carregarDados();
  }

  @override
  void dispose() {
    _buscaController.dispose();
    super.dispose();
  }

  bool get _temStepUpAtivo => _api.hasValidStepUpSession;
  String? get _stepUpToken => _api.stepUpToken;
  DateTime? get _stepUpExpiresAt => _api.stepUpExpiresAt;

  Future<void> _carregarDados() async {
    setState(() => _carregando = true);
    try {
      final perfil = await _api.getOwnerProfile();
      final empresas = await _api.getOwnerCompanies(
        status: _filtroStatus,
        search: _buscaController.text,
        classification: _filtroClassificacao,
      );
      final logs = await _api.getOwnerAuditLogs(
        limit: 50,
        excludeTestExamples: _ocultarTestesAuditoria,
      );

      if (!mounted) return;
      setState(() {
        _perfilProprietario = perfil;
        _empresas = empresas;
        _logsAuditoria = logs;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Erro ao carregar dados: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<bool> _garantirStepUpAuth(String acaoDescricao) async {
    if (_temStepUpAtivo) return true;

    final senhaController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.45)),
        ),
        title: const Row(
          children: [
            Icon(Icons.security_rounded, color: Color(0xFFA855F7)),
            SizedBox(width: 8),
            Expanded(
              child: Text('Autenticação Reforçada (10m)', style: TextStyle(color: Colors.white, fontSize: 17)),
            ),
          ],
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Confirme sua senha de proprietário para "$acaoDescricao". A autorização vale por 10 minutos para todas as telas do SuperAdmin.',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: senhaController,
                obscureText: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Sua Senha',
                  labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                  filled: true,
                  fillColor: const Color(0xFF0D0714),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                validator: (val) =>
                    (val == null || val.isEmpty) ? 'Informe sua senha' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFA855F7),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              if (formKey.currentState?.validate() ?? false) {
                try {
                  await _api.ownerStepUpAuth(
                    senhaController.text.trim(),
                    reason: acaoDescricao,
                  );
                  if (mounted) setState(() {});
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                } catch (err) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Falha na reautenticação: $err'), backgroundColor: Colors.redAccent),
                    );
                  }
                }
              }
            },
            child: const Text('Confirmar Senha'),
          ),
        ],
      ),
    );

    return result ?? false;
  }

  // ── Logout Seguro e Desconexão de Sessão do Proprietário ─────────────────

  Future<void> _confirmarESair() async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.logout_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Expanded(
              child: Text('Sair da Conta', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        content: const Text(
          'Deseja realmente sair da Central do Proprietário?\n\nAs credenciais de acesso desta sessão serão removidas com segurança deste dispositivo.\n\n(O banco offline e as fichas locais são preservados integralmente).',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sair da Conta'),
          ),
        ],
      ),
    );

    if (confirmar != true || !mounted) return;

    // 1. Tentar revogar sessão reforçada no servidor (com fail-safe se offline)
    if (_stepUpToken != null) {
      try {
        await _api.ownerRevokeStepUp(stepUpToken: _stepUpToken);
      } catch (e) {
        debugPrint('Aviso: falha de rede ao revogar step-up no backend: $e');
      }
    }

    // 2. Limpar token em memória no cliente
    _api.clearToken();

    // 3. Limpar chaves da sessão persistida em SharedPreferences
    // NOTA DE SEGURANÇA: Não executar prefs.clear() para preservar banco offline e fichas
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('jwt_token');
      await prefs.remove('user_role');
      await prefs.remove('user_id');
      await prefs.remove('user_name');
      await prefs.remove('company_id');
      await prefs.remove('company_name');
      await prefs.remove('owner_session');
    } catch (e) {
      debugPrint('Aviso ao remover credenciais locais: $e');
    }

    // 4. Voltar ao Login removendo todas as telas da pilha
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    }
  }

  // ── Modal de Configuração de Taxa da Plataforma ───────────────────────────

  void _abrirModalConfigurarTaxa(Map<String, dynamic> empresa) {
    final taxaController = TextEditingController(
      text: empresa['currentRate'] != null
          ? (empresa['currentRate']['ratePercentage'] as num).toString()
          : '2.50',
    );
    final motivoController = TextEditingController();
    DateTime dataInicio = DateTime.now();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            'Remuneração Lumora — ${empresa['name']}',
            style: const TextStyle(color: Colors.white, fontSize: 18),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A remuneração da plataforma é um percentual configurável por empresa com vigência e histórico contratual. 2,5% é apenas um exemplo de referência. Zero significa gratuidade contratada.',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: taxaController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                  decoration: InputDecoration(
                    labelText: 'Percentual da Taxa Lumora (%)',
                    labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                    suffixText: '%',
                    suffixStyle: const TextStyle(color: Color(0xFFD8B4FE), fontWeight: FontWeight.bold),
                    filled: true,
                    fillColor: const Color(0xFF0D0714),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Início da Vigência', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                  subtitle: Text(
                    _dateFormat.format(dataInicio),
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.calendar_month_rounded, color: Color(0xFFA855F7)),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: dataInicio,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035),
                      );
                      if (picked != null) {
                        setDialogState(() => dataInicio = picked);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: motivoController,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: 'Justificativa Contratual *',
                    labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                    hintText: 'Ex: Contrato de prestação de serviços renovado com reajuste',
                    hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    filled: true,
                    fillColor: const Color(0xFF0D0714),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D0714),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2D1B4E)),
                  ),
                  child: const Text(
                    '⚠️ A alteração não retroage nem altera comissões de 20%/25% ou 10% dos vendedores.',
                    style: TextStyle(color: Color(0xFFFBBF24), fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                final taxa = double.tryParse(taxaController.text.replaceAll(',', '.'));
                if (taxa == null || taxa < 0 || taxa > 100) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Taxa deve ser um valor numérico entre 0 e 100%')),
                  );
                  return;
                }
                if (motivoController.text.trim().length < 5) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Justificativa deve conter no mínimo 5 caracteres')),
                  );
                  return;
                }

                final authed = await _garantirStepUpAuth('Configuração de Taxa Lumora para ${empresa['name']}');
                if (!authed || !mounted) return;

                try {
                  await _api.setOwnerCompanyRate(
                    empresa['id'],
                    ratePercentage: taxa,
                    effectiveFrom: dataInicio,
                    reason: motivoController.text.trim(),
                    stepUpToken: _api.stepUpToken,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _carregarDados();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Taxa contratual de $taxa% gravada com sucesso para ${empresa['name']}!'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Erro ao gravar taxa: $e'), backgroundColor: Colors.redAccent),
                    );
                  }
                }
              },
              child: const Text('Gravar Contrato'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Acesso de Suporte Auditado como Admin da Empresa ──────────────────────

  Future<void> _acessarComoAdminSuporte(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString() ?? '';
    if (compId.isEmpty) return;
    final compName = (empresa['tradeName']?.toString().trim().isNotEmpty == true)
        ? empresa['tradeName'].toString()
        : (empresa['name'] ?? 'Empresa').toString();

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.5)),
        ),
        title: const Row(
          children: [
            Icon(Icons.support_agent_rounded, color: Color(0xFFA855F7)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Acessar como Admin (Suporte)',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ],
        ),
        content: Text(
          'Você entrará em modo suporte auditado na empresa "$compName" sem desconectar o administrador real.\n\nUma barra superior fixa permitirá voltar ao SuperAdmin a qualquer momento.',
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFA855F7),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Entrar como Suporte'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _carregando = true);
    try {
      final res = await _api.startSuperAdminSupportLogin(
        compId,
        reason: 'Acesso técnico de suporte via SuperAdmin',
      );
      final supportToken = res['token']?.toString() ?? '';
      if (supportToken.isEmpty) {
        throw Exception('Token de suporte não retornado pelo servidor.');
      }

      final prefs = await SharedPreferences.getInstance();
      final prevToken = prefs.getString('jwt_token');
      final prevRole = prefs.getString('user_role');
      final prevUserId = prefs.getString('user_id');
      final prevUserName = prefs.getString('user_name');
      final prevCompanyId = prefs.getString('company_id');
      final prevCompanyName = prefs.getString('company_name');
      final prevOwnerSession = prefs.getString('owner_session');

      if (prevToken != null) {
        await prefs.setString('support_restore_token', prevToken);
      }
      if (prevRole != null) {
        await prefs.setString('support_restore_role', prevRole);
      }
      if (prevUserId != null) {
        await prefs.setString('support_restore_user_id', prevUserId);
      }
      if (prevUserName != null) {
        await prefs.setString('support_restore_user_name', prevUserName);
      }
      if (prevCompanyId != null) {
        await prefs.setString('support_restore_company_id', prevCompanyId);
      }
      if (prevCompanyName != null) {
        await prefs.setString('support_restore_company_name', prevCompanyName);
      }
      if (prevOwnerSession != null) {
        await prefs.setString('support_restore_owner_session', prevOwnerSession);
      }

      await prefs.setString('jwt_token', supportToken);
      await prefs.setString('user_role', 'ADMIN');
      await prefs.setString('user_name', '${prevUserName ?? 'SuperAdmin'} (Suporte)');
      await prefs.setString('company_id', compId);
      await prefs.setString('company_name', compName);
      await prefs.setBool('support_mode_active', true);
      await prefs.setString('support_mode_company_name', compName);

      _api.setToken(supportToken);
      _api.setCompanyDisplayName(compName);

      // Limpa cache da empresa anterior e aplica imediatamente as flags e regime da empresa alvo
      await CompanyFeaturesProvider.instance.resetToFull();
      final hasInlineFeatures =
          res['companyFeatures'] is Map || res['planPreset'] != null;
      if (hasInlineFeatures) {
        await CompanyFeaturesProvider.instance.applyFromPayload(res);
      } else {
        try {
          final freshFeatures = await _api.getCompanyFeatures();
          await CompanyFeaturesProvider.instance.applyFromPayload(freshFeatures);
        } catch (_) {
          final fallbackFlags = _extractCompanyFlags(empresa);
          final fallbackRegime = _extractCompanyRegime(empresa);
          await CompanyFeaturesProvider.instance.applyFromPayload({
            'planPreset': empresa['planPreset']?.toString() ??
                CompanyFeaturesEngine.deducePreset(fallbackFlags),
            'companyFeatures': fallbackFlags,
            'operationalRegime': fallbackRegime.toJson(),
          });
        }
      }

      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AdminDashboard()),
        (route) => false,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Falha ao iniciar modo suporte: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  // ── Modal de Suspensão / Reativação ───────────────────────────────────────

  void _abrirModalStatus(Map<String, dynamic> empresa) {
    final currentCommercial =
        (empresa['commercialStatus'] ?? (empresa['status'] == 'SUSPENDED' ? 'SUSPENDED' : 'ACTIVE')).toString();
    final isSuspenso = currentCommercial == 'SUSPENDED' || empresa['status'] == 'SUSPENDED';
    String selectedStatus = isSuspenso ? 'ACTIVE' : 'SUSPENDED';

    final motivoController = TextEditingController(
      text: empresa['commercialStatusReason']?.toString() ?? '',
    );

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.4)),
          ),
          title: Text(
            'Governança Comercial — ${empresa['name']}',
            style: const TextStyle(color: Colors.white, fontSize: 17),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                value: selectedStatus,
                dropdownColor: const Color(0xFF160D24),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Situação Comercial',
                  labelStyle: const TextStyle(color: Color(0xFFD8B4FE)),
                  filled: true,
                  fillColor: const Color(0xFF0D0714),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                items: const [
                  DropdownMenuItem(value: 'ACTIVE', child: Text('Ativa (Operação Normal)')),
                  DropdownMenuItem(value: 'WARNING', child: Text('Em Aviso (Banner no Admin)')),
                  DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspensa (Bloqueia Login e App)')),
                ],
                onChanged: (val) {
                  if (val != null) setDialogState(() => selectedStatus = val);
                },
              ),
              const SizedBox(height: 14),
              TextField(
                controller: motivoController,
                maxLines: 2,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'Motivo / Justificativa *',
                  labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                  hintText: 'Ex: Pendência financeira ou acordo regularizado',
                  hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  filled: true,
                  fillColor: const Color(0xFF0D0714),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: selectedStatus == 'ACTIVE'
                    ? Colors.green
                    : selectedStatus == 'WARNING'
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFFEF4444),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                if (motivoController.text.trim().length < 5) {
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    const SnackBar(content: Text('Informe uma justificativa válida com no mínimo 5 caracteres')),
                  );
                  return;
                }

                final authed = await _garantirStepUpAuth('Governança Comercial de ${empresa['name']}');
                if (!authed || !mounted) return;

                try {
                  await _api.setOwnerCompanyStatus(
                    empresa['id'],
                    status: selectedStatus,
                    reason: motivoController.text.trim(),
                    stepUpToken: _stepUpToken,
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _carregarDados();
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text('Situação de ${empresa['name']} atualizada para $selectedStatus.'),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text('Erro ao atualizar status: $e'), backgroundColor: Colors.redAccent),
                    );
                  }
                }
              },
              child: const Text('Salvar Status'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Modal de Detalhes da Empresa ──────────────────────────────────────────

  void _abrirDetalhesEmpresa(String empresaId) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0F172A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FutureBuilder<Map<String, dynamic>>(
        future: _api.getOwnerCompanyDetails(empresaId),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const SizedBox(
              height: 300,
              child: Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8))),
            );
          }

          final c = snapshot.data!;
          final rates = (c['rateHistory'] as List?) ?? [];
          final usersByRole = (c['usersByRole'] as Map<String, dynamic>?) ?? {};

          return DraggableScrollableSheet(
            initialChildSize: 0.85,
            maxChildSize: 0.95,
            minChildSize: 0.5,
            expand: false,
            builder: (_, scrollController) => ListView(
              controller: scrollController,
              padding: const EdgeInsets.all(20),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (c['tradeName']?.toString().trim().isNotEmpty == true)
                                ? c['tradeName'].toString()
                                : (c['name'] ?? '').toString(),
                            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          if (c['tradeName']?.toString().trim().isNotEmpty == true && c['name'] != null)
                            Text('Identificação: ${c['name']}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                          if (c['legalName'] != null)
                            Text(c['legalName'], style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_rounded, color: Color(0xFFD8B4FE)),
                      tooltip: 'Editar Nome / Dados',
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _abrirModalEditarEmpresa(c);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Cartão de Contato Administrativo
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Contato Administrativo', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      Text('Responsável: ${c['adminContactName'] ?? "Não informado"}', style: const TextStyle(color: Colors.white, fontSize: 13)),
                      Text('E-mail: ${c['adminContactEmail'] ?? "Não informado"}', style: const TextStyle(color: Colors.white, fontSize: 13)),
                      Text('Telefone: ${c['adminContactPhone'] ?? "Não informado"}', style: const TextStyle(color: Colors.white, fontSize: 13)),
                      if (c['cnpj'] != null) Text('CNPJ: ${c['cnpj']}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Distribuição de Usuários
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Usuários Ativos (${c['userCount'] ?? 0})', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 13, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: usersByRole.entries.map((e) => Chip(
                          backgroundColor: const Color(0xFF0F172A),
                          side: const BorderSide(color: Color(0xFF334155)),
                          label: Text('${e.key}: ${e.value}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                        )).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Histórico de Vigências de Taxa
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text('Histórico de Vigências da Taxa Lumora', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.edit_note_rounded, size: 18, color: Color(0xFF38BDF8)),
                      label: const Text('Nova Vigência', style: TextStyle(color: Color(0xFF38BDF8), fontSize: 12)),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _abrirModalConfigurarTaxa(c);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (rates.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(12)),
                    child: const Text('Nenhuma taxa configurada para este contrato.', style: TextStyle(color: Color(0xFFFBBF24), fontSize: 13)),
                  )
                else
                  ...rates.map((r) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: r['effectiveTo'] == null ? const Color(0xFF38BDF8).withOpacity(0.5) : const Color(0xFF334155),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Versão ${r['version']} — ${r['ratePercentage']}%',
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            if (r['effectiveTo'] == null)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(color: Colors.green.withOpacity(0.2), borderRadius: BorderRadius.circular(6)),
                                child: const Text('Vigente Hoje', style: TextStyle(color: Colors.greenAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Início: ${_dateFormat.format(DateTime.parse(r['effectiveFrom']))} ${r['effectiveTo'] != null ? "• Término: ${_dateFormat.format(DateTime.parse(r['effectiveTo']))}" : "• Em aberto"}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        ),
                        if (r['reason'] != null)
                          Text('Motivo: ${r['reason']}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        if (r['createdByName'] != null)
                          Text('Autor: ${r['createdByName']}', style: const TextStyle(color: Color(0xFF64748B), fontSize: 11)),
                      ],
                    ),
                  )),
              ],
            ),
          );
        },
      ),
    );
  }

  Map<String, bool> _extractCompanyFlags(Map<String, dynamic> empresa) {
    final raw = empresa['companyFeatures'] ?? empresa['featureFlags'];
    final map = raw is Map ? raw.map((k, v) => MapEntry(k.toString(), v)) : null;
    final parsed = CompanyFeatures.fromJson(
      map,
      presetFallback: empresa['planPreset']?.toString(),
    );
    return Map<String, bool>.from(parsed.flags);
  }

  CompanyOperationalRegime _extractCompanyRegime(Map<String, dynamic> empresa) {
    final raw = empresa['operationalRegime'] ?? empresa['operationalConfig'];
    if (raw is Map) {
      return CompanyOperationalRegime.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return CompanyOperationalRegime.defaults();
  }

  Widget _buildRegimeOperacionalCard({
    required CompanyOperationalRegime regime,
    required bool worksWithCovers,
    required TextEditingController minPriceCtrl,
    required ValueChanged<CompanyOperationalRegime> onRegimeChanged,
    required ValueChanged<bool> onWorksWithCoversChanged,
  }) {
    final cycleDayItems = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: 0, child: Text('Último dia do mês (automático)')),
      ...List.generate(
        28,
        (i) => DropdownMenuItem(
          value: i + 1,
          child: Text('Dia ${i + 1} (ciclo dia ${i + 1} a dia ${i + 1})'),
        ),
      ),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0D0714),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.calendar_month_rounded, color: Color(0xFFA855F7), size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Regime Financeiro & Regras da Empresa',
                  style: TextStyle(
                    color: Color(0xFFD8B4FE),
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Configurável em qualquer empresa (Diária ou Mensal). O QR Code de indicação do Fotógrafo é sempre preservado.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            value: regime.closingMode,
            dropdownColor: const Color(0xFF160D24),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: const InputDecoration(
              labelText: 'Regime de Fechamento da Equipe',
              labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'DAILY', child: Text('Diário (Modelo Hiper Photos)')),
              DropdownMenuItem(value: 'MONTHLY', child: Text('Mensal / Período (Modelo Fox Fotos)')),
            ],
            onChanged: (v) {
              if (v != null) {
                onRegimeChanged(regime.copyWith(closingMode: v));
              }
            },
          ),
          if (regime.isMonthly) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              value: (regime.closingCycleDay >= 0 && regime.closingCycleDay <= 28)
                  ? regime.closingCycleDay
                  : 1,
              dropdownColor: const Color(0xFF160D24),
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
              decoration: const InputDecoration(
                labelText: 'Dia de Corte do Ciclo Mensal',
                labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                isDense: true,
              ),
              items: cycleDayItems,
              onChanged: (v) {
                if (v != null) {
                  onRegimeChanged(regime.copyWith(closingCycleDay: v));
                }
              },
            ),
          ],
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Trabalha com Capas / Métricas de Capas',
              style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              'Desligar remove 100% menções a Capa no app (mantém QR do Fotógrafo).',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
            ),
            value: worksWithCovers,
            onChanged: onWorksWithCoversChanged,
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Exigir Foto do Comprovante na Venda',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            subtitle: const Text(
              'Se desligado, a venda conclui sem foto (foto fica opcional como respaldo).',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
            ),
            value: regime.requireSaleReceiptPhoto,
            onChanged: (v) =>
                onRegimeChanged(regime.copyWith(requireSaleReceiptPhoto: v)),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Trava de Preço Mínimo por Book (com PIN)',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            subtitle: const Text(
              'Bloqueia venda abaixo de (mínimo × quantidade) sem aprovação ou PIN do Admin.',
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
            ),
            value: regime.minBookSalePriceEnabled,
            onChanged: (v) {
              if (v && minPriceCtrl.text.trim().isEmpty) {
                minPriceCtrl.text = '300.00';
              }
              onRegimeChanged(regime.copyWith(minBookSalePriceEnabled: v));
            },
          ),
          if (regime.minBookSalePriceEnabled)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: minPriceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Valor Mínimo por Book (R\$)',
                  hintText: 'Ex: 300.00',
                  hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                  prefixText: 'R\$ ',
                  isDense: true,
                ),
              ),
            ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Exigir Assinatura Digital no Vale',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            value: regime.requireAdvanceSignature,
            onChanged: (v) =>
                onRegimeChanged(regime.copyWith(requireAdvanceSignature: v)),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Desconto Integral Automático de Vales no Fechamento',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            value: regime.autoDeductAdvancesOnClosing,
            onChanged: (v) =>
                onRegimeChanged(regime.copyWith(autoDeductAdvancesOnClosing: v)),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Exibir Extrato Mensal no App do Funcionário',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            value: regime.showMonthlyExtractToStaff,
            onChanged: (v) =>
                onRegimeChanged(regime.copyWith(showMonthlyExtractToStaff: v)),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            activeColor: const Color(0xFFA855F7),
            title: const Text(
              'Habilitar Campo Salário Base Fixo por Funcionário',
              style: TextStyle(color: Colors.white, fontSize: 12.5),
            ),
            value: regime.enableBaseSalaryField,
            onChanged: (v) =>
                onRegimeChanged(regime.copyWith(enableBaseSalaryField: v)),
          ),
        ],
      ),
    );
  }

  Future<void> _abrirConfiguradorModulosDireto(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString() ?? '';
    if (compId.isEmpty) return;
    final compTitle = (empresa['tradeName']?.toString().trim().isNotEmpty == true)
        ? empresa['tradeName'].toString()
        : (empresa['name'] ?? 'Empresa').toString();
    final initialFlags = _extractCompanyFlags(empresa);
    final initialPreset = (empresa['planPreset']?.toString().isNotEmpty == true)
        ? empresa['planPreset'].toString()
        : CompanyFeaturesEngine.deducePreset(initialFlags);

    final result = await showCompanyFeaturesConfiguratorSheet(
      context,
      companyTitle: compTitle,
      initialPreset: initialPreset,
      initialFlags: initialFlags,
      confirmButtonLabel: 'Salvar Módulos',
    );
    if (result == null || !mounted) return;

    final authed = await _garantirStepUpAuth('Atualização de módulos da empresa $compTitle');
    if (!authed || !mounted) return;

    try {
      final resp = await _api.updateOwnerCompany(
        compId,
        {
          'planPreset': result.planPreset,
          'featureFlags': result.featureFlags,
        },
        stepUpToken: _stepUpToken,
      );
      _carregarDados();
      if (!mounted) return;
      final impacted = (resp['impactedActiveUsersCount'] is num)
          ? (resp['impactedActiveUsersCount'] as num).toInt()
          : 0;
      final presetLabel = CompanyFeaturesEngine.presetLabelPtBr(result.planPreset);
      final msg = impacted > 0
          ? 'Módulos salvos ($presetLabel · ${result.enabledCount}/32). Atenção: $impacted usuário(s) de perfil desabilitado terão novas sessões bloqueadas sem perda de histórico.'
          : 'Módulos atualizados: $presetLabel (${result.enabledCount}/32 funções ativas).';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: impacted > 0 ? const Color(0xFFD97706) : Colors.green,
          duration: Duration(seconds: impacted > 0 ? 6 : 3),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao salvar módulos: $e'), backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  // ── Modal de Cadastro de Empresa ──────────────────────────────────────────

  void _abrirModalNovaEmpresa() {
    final nomeController = TextEditingController();
    final cnpjController = TextEditingController();
    final razaoController = TextEditingController();
    final fantasiaController = TextEditingController();
    final contatoNomeController = TextEditingController();
    final contatoEmailController = TextEditingController();
    final contatoTelefoneController = TextEditingController();
    final taxaInicialController = TextEditingController(text: '2.50');
    final justificativaController = TextEditingController(text: 'Contrato de adesão inicial');
    final adminNameController = TextEditingController();
    final adminCpfController = TextEditingController();
    final adminEmailController = TextEditingController();
    final adminPasswordController = TextEditingController();
    bool obscureAdminPassword = true;
    String selectedCommercialStatus = 'ACTIVE';
    String selectedClassification = 'OPERATIONAL';
    String selectedPlanPreset = 'FULL';
    Map<String, bool> selectedFeatureFlags = CompanyFeaturesEngine.fullPresetFlags;
    CompanyOperationalRegime selectedRegime = CompanyOperationalRegime.defaults();
    final minBookPriceCtrl = TextEditingController(text: '300.00');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Nova Empresa Contratante', style: TextStyle(color: Colors.white, fontSize: 18)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nomeController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'Nome de Identificação *', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: fantasiaController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Nome Comercial / Fantasia (White-label)',
                    hintText: 'Ex: Hyper Fotos, Moura Select Fotos',
                    hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    labelStyle: TextStyle(color: Color(0xFFA855F7)),
                  ),
                ),
                TextField(
                  controller: razaoController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'Razão Social', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: cnpjController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'CNPJ', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoNomeController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'Contato Administrativo', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoEmailController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'E-mail do Contato', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoTelefoneController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'Telefone / WhatsApp', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: taxaInicialController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Taxa Lumora Caixa Real (%)',
                    labelStyle: TextStyle(color: Color(0xFFA855F7)),
                    suffixText: '%',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: selectedCommercialStatus,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Status Comercial',
                    labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ACTIVE', child: Text('Ativa')),
                    DropdownMenuItem(value: 'WARNING', child: Text('Em Aviso (Banner no Admin)')),
                    DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspensa (Bloqueio Total)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedCommercialStatus = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: selectedClassification,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Classificação da Empresa',
                    labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'OPERATIONAL',
                      child: Text('Operacional (Empresa Real)'),
                    ),
                    DropdownMenuItem(
                      value: 'TEST_DEMO',
                      child: Text('Teste / Demo (Excluível)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedClassification = v);
                  },
                ),
                TextField(
                  controller: justificativaController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(labelText: 'Justificativa Contratual / Aviso', labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D0714),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFA855F7).withOpacity(0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.admin_panel_settings_rounded,
                            color: Color(0xFFA855F7),
                            size: 18,
                          ),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Administrador Inicial da Empresa',
                              style: TextStyle(
                                color: Color(0xFFD8B4FE),
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Defina nome, CPF/e-mail e senha de acesso do administrador (você poderá gerenciar ou adicionar outros depois).',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: adminNameController,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'Nome do Administrador',
                          hintText: 'Ex: Maurício Silva',
                          hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                        ),
                      ),
                      TextField(
                        controller: adminCpfController,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'CPF do Administrador (Login)',
                          hintText: 'Somente números (11 dígitos)',
                          hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                        ),
                      ),
                      TextField(
                        controller: adminEmailController,
                        keyboardType: TextInputType.emailAddress,
                        style: const TextStyle(color: Colors.white),
                        decoration: const InputDecoration(
                          labelText: 'E-mail de Login (Opcional)',
                          hintText: 'admin@empresa.com',
                          hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                          labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                        ),
                      ),
                      TextField(
                        controller: adminPasswordController,
                        obscureText: obscureAdminPassword,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: 'Senha Inicial (mín. 6 caracteres)',
                          labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                          suffixIcon: IconButton(
                            icon: Icon(
                              obscureAdminPassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: const Color(0xFFD8B4FE),
                              size: 18,
                            ),
                            onPressed: () => setDialogState(
                              () => obscureAdminPassword = !obscureAdminPassword,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                CompanyFeaturesSummaryCard(
                  planPreset: selectedPlanPreset,
                  featureFlags: selectedFeatureFlags,
                  onConfigureTap: () async {
                    final sel = await showCompanyFeaturesConfiguratorSheet(
                      dialogCtx,
                      companyTitle: nomeController.text.trim().isNotEmpty
                          ? nomeController.text.trim()
                          : 'Nova Empresa',
                      initialPreset: selectedPlanPreset,
                      initialFlags: selectedFeatureFlags,
                      confirmButtonLabel: 'Aplicar ao Cadastro',
                    );
                    if (sel != null) {
                      setDialogState(() {
                        selectedPlanPreset = sel.planPreset;
                        selectedFeatureFlags = sel.featureFlags;
                        if (sel.planPreset == 'MONTHLY_COMMISSION') {
                          selectedRegime = CompanyOperationalRegime.foxDefaults();
                          minBookPriceCtrl.text = '300.00';
                        }
                      });
                    }
                  },
                ),
                _buildRegimeOperacionalCard(
                  regime: selectedRegime,
                  worksWithCovers: selectedFeatureFlags['estoqueCapas'] != false,
                  minPriceCtrl: minBookPriceCtrl,
                  onRegimeChanged: (next) =>
                      setDialogState(() => selectedRegime = next),
                  onWorksWithCoversChanged: (v) {
                    setDialogState(() {
                      selectedFeatureFlags = Map<String, bool>.from(selectedFeatureFlags)
                        ..['estoqueCapas'] = v;
                      selectedPlanPreset =
                          CompanyFeaturesEngine.deducePreset(selectedFeatureFlags);
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFA855F7), foregroundColor: Colors.white),
              onPressed: () async {
                if (nomeController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Nome é obrigatório')));
                  return;
                }

                final admName = adminNameController.text.trim();
                final admCpfDigits = adminCpfController.text.replaceAll(RegExp(r'\D'), '');
                final admEmail = adminEmailController.text.trim();
                final admPass = adminPasswordController.text;
                final wantsInitialAdmin = admName.isNotEmpty ||
                    admCpfDigits.isNotEmpty ||
                    admEmail.isNotEmpty ||
                    admPass.isNotEmpty;

                if (wantsInitialAdmin) {
                  if (admName.isEmpty) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('Informe o Nome do Administrador inicial.'),
                        backgroundColor: Colors.orangeAccent,
                      ),
                    );
                    return;
                  }
                  if (admCpfDigits.length != 11) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('Informe um CPF válido (11 dígitos) para o Administrador inicial.'),
                        backgroundColor: Colors.orangeAccent,
                      ),
                    );
                    return;
                  }
                  if (admPass.trim().length < 6) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('A senha inicial do Administrador deve ter no mínimo 6 caracteres.'),
                        backgroundColor: Colors.orangeAccent,
                      ),
                    );
                    return;
                  }
                }

                final authed = await _garantirStepUpAuth('Cadastro de nova empresa contratante');
                if (!authed || !mounted) return;

                try {
                  final taxa = double.tryParse(taxaInicialController.text.replaceAll(',', '.')) ?? 2.5;
                  final effectiveContactName = contatoNomeController.text.trim().isNotEmpty
                      ? contatoNomeController.text.trim()
                      : admName;
                  final effectiveContactEmail = contatoEmailController.text.trim().isNotEmpty
                      ? contatoEmailController.text.trim()
                      : admEmail;

                  final parsedMinReais = double.tryParse(
                    minBookPriceCtrl.text.trim().replaceAll(',', '.'),
                  );
                  final minPriceCents = selectedRegime.minBookSalePriceEnabled
                      ? ((parsedMinReais != null && parsedMinReais > 0)
                          ? (parsedMinReais * 100).round()
                          : 30000)
                      : null;

                  await _api.createOwnerCompany({
                    'name': nomeController.text.trim(),
                    'tradeName': fantasiaController.text.trim(),
                    'legalName': razaoController.text.trim(),
                    'cnpj': cnpjController.text.trim(),
                    'adminContactName': effectiveContactName,
                    'adminContactEmail': effectiveContactEmail,
                    'adminContactPhone': contatoTelefoneController.text.trim(),
                    'initialRatePercentage': taxa,
                    'platformFeePercent': taxa,
                    'classification': selectedClassification,
                    'commercialStatus': selectedCommercialStatus,
                    'commercialStatusReason': justificativaController.text.trim(),
                    'initialRateReason': justificativaController.text.trim(),
                    'planPreset': selectedPlanPreset,
                    'featureFlags': selectedFeatureFlags,
                    'closingMode': selectedRegime.closingMode,
                    'closingCycleDay': selectedRegime.closingCycleDay,
                    'requireSaleReceiptPhoto': selectedRegime.requireSaleReceiptPhoto,
                    'minBookSalePriceEnabled': selectedRegime.minBookSalePriceEnabled,
                    'minBookSalePriceCents': minPriceCents,
                    'requireAdvanceSignature': selectedRegime.requireAdvanceSignature,
                    'autoDeductAdvancesOnClosing': selectedRegime.autoDeductAdvancesOnClosing,
                    'showMonthlyExtractToStaff': selectedRegime.showMonthlyExtractToStaff,
                    'enableBaseSalaryField': selectedRegime.enableBaseSalaryField,
                    if (wantsInitialAdmin) 'adminName': admName,
                    if (wantsInitialAdmin) 'adminCpf': admCpfDigits,
                    if (wantsInitialAdmin && admEmail.isNotEmpty) 'adminEmail': admEmail,
                    if (wantsInitialAdmin) 'adminPassword': admPass,
                  }, stepUpToken: _stepUpToken);

                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _carregarDados();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          wantsInitialAdmin
                              ? 'Empresa e Administrador inicial cadastrados com sucesso!'
                              : 'Empresa cadastrada com sucesso!',
                        ),
                        backgroundColor: Colors.green,
                      ),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro: $e'), backgroundColor: Colors.redAccent));
                  }
                }
              },
              child: const Text('Cadastrar'),
            ),
          ],
        ),
      ),
    );
  }

  // ── Modal de Edição Cadastral e Nome Comercial (White-label) ─────────────

  void _abrirModalEditarEmpresa(Map<String, dynamic> empresa) {
    final nomeController = TextEditingController(text: empresa['name']?.toString() ?? '');
    final fantasiaController = TextEditingController(text: empresa['tradeName']?.toString() ?? '');
    final razaoController = TextEditingController(text: empresa['legalName']?.toString() ?? '');
    final cnpjController = TextEditingController(text: empresa['cnpj']?.toString() ?? '');
    final contatoNomeController = TextEditingController(text: empresa['adminContactName']?.toString() ?? '');
    final contatoEmailController = TextEditingController(text: empresa['adminContactEmail']?.toString() ?? '');
    final contatoTelefoneController = TextEditingController(text: empresa['adminContactPhone']?.toString() ?? '');
    final initialFee = empresa['platformFeePercent'] ?? empresa['currentRate']?['ratePercentage'] ?? 2.50;
    final taxaController = TextEditingController(text: initialFee.toString());
    String selectedCommercialStatus =
        (empresa['commercialStatus'] ?? (empresa['status'] == 'SUSPENDED' ? 'SUSPENDED' : 'ACTIVE')).toString();
    if (!['ACTIVE', 'WARNING', 'SUSPENDED'].contains(selectedCommercialStatus)) {
      selectedCommercialStatus = 'ACTIVE';
    }
    final motivoComercialController =
        TextEditingController(text: empresa['commercialStatusReason']?.toString() ?? '');
    Map<String, bool> selectedFeatureFlags = _extractCompanyFlags(empresa);
    String selectedPlanPreset = (empresa['planPreset']?.toString().isNotEmpty == true)
        ? empresa['planPreset'].toString()
        : CompanyFeaturesEngine.deducePreset(selectedFeatureFlags);
    CompanyOperationalRegime selectedRegime = _extractCompanyRegime(empresa);
    final minBookPriceCtrl = TextEditingController(
      text: selectedRegime.minBookSalePriceCents != null
          ? (selectedRegime.minBookSalePriceCents! / 100.0).toStringAsFixed(2)
          : '300.00',
    );

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Editar Empresa — ${empresa['tradeName'] ?? empresa['name'] ?? ''}',
              style: const TextStyle(color: Colors.white, fontSize: 17)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nomeController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'Nome de Identificação *',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: fantasiaController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Nome Comercial / White-label',
                    hintText: 'Ex: Hyper Fotos, Moura Select Fotos',
                    hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    labelStyle: TextStyle(color: Color(0xFFA855F7)),
                  ),
                ),
                TextField(
                  controller: razaoController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'Razão Social',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: cnpjController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'CNPJ',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoNomeController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'Contato Administrativo',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoEmailController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'E-mail do Contato',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                TextField(
                  controller: contatoTelefoneController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'Telefone / WhatsApp',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: taxaController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Taxa Lumora Caixa Real (%)',
                    labelStyle: TextStyle(color: Color(0xFFA855F7)),
                    suffixText: '%',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: selectedCommercialStatus,
                  dropdownColor: const Color(0xFF160D24),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Status Comercial',
                    labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ACTIVE', child: Text('Ativa')),
                    DropdownMenuItem(value: 'WARNING', child: Text('Em Aviso (Banner)')),
                    DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspensa (Bloqueio Total)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedCommercialStatus = v);
                  },
                ),
                TextField(
                  controller: motivoComercialController,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                      labelText: 'Motivo / Observação Comercial',
                      labelStyle: TextStyle(color: Color(0xFF94A3B8))),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFA855F7)),
                      foregroundColor: const Color(0xFFD8B4FE),
                      backgroundColor: const Color(0xFF0D0714),
                      padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.admin_panel_settings_rounded, size: 18),
                    label: const Text(
                      'Gerenciar Administradores (Nome, Login e Senha)',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _abrirModalAdministradoresEmpresa(empresa);
                    },
                  ),
                ),
                const SizedBox(height: 10),
                CompanyFeaturesSummaryCard(
                  planPreset: selectedPlanPreset,
                  featureFlags: selectedFeatureFlags,
                  onConfigureTap: () async {
                    final sel = await showCompanyFeaturesConfiguratorSheet(
                      dialogCtx,
                      companyTitle: (fantasiaController.text.trim().isNotEmpty
                              ? fantasiaController.text.trim()
                              : nomeController.text.trim()),
                      initialPreset: selectedPlanPreset,
                      initialFlags: selectedFeatureFlags,
                      confirmButtonLabel: 'Aplicar Alterações',
                    );
                    if (sel != null) {
                      setDialogState(() {
                        selectedPlanPreset = sel.planPreset;
                        selectedFeatureFlags = sel.featureFlags;
                        if (sel.planPreset == 'MONTHLY_COMMISSION') {
                          selectedRegime = CompanyOperationalRegime.foxDefaults();
                          minBookPriceCtrl.text = '300.00';
                        }
                      });
                    }
                  },
                ),
                _buildRegimeOperacionalCard(
                  regime: selectedRegime,
                  worksWithCovers: selectedFeatureFlags['estoqueCapas'] != false,
                  minPriceCtrl: minBookPriceCtrl,
                  onRegimeChanged: (next) =>
                      setDialogState(() => selectedRegime = next),
                  onWorksWithCoversChanged: (v) {
                    setDialogState(() {
                      selectedFeatureFlags = Map<String, bool>.from(selectedFeatureFlags)
                        ..['estoqueCapas'] = v;
                      selectedPlanPreset =
                          CompanyFeaturesEngine.deducePreset(selectedFeatureFlags);
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFA855F7),
                  foregroundColor: Colors.white),
              onPressed: () async {
                if (nomeController.text.trim().isEmpty) {
                  ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(content: Text('Nome é obrigatório')));
                  return;
                }
                final authed = await _garantirStepUpAuth('Edição cadastral da empresa ${empresa['name']}');
                if (!authed || !mounted) return;
                final parsedFee = double.tryParse(taxaController.text.replaceAll(',', '.'));
                final parsedMinReais = double.tryParse(
                  minBookPriceCtrl.text.trim().replaceAll(',', '.'),
                );
                final minPriceCents = selectedRegime.minBookSalePriceEnabled
                    ? ((parsedMinReais != null && parsedMinReais > 0)
                        ? (parsedMinReais * 100).round()
                        : 30000)
                    : null;
                try {
                  final resp = await _api.updateOwnerCompany(
                    empresa['id'].toString(),
                    {
                      'name': nomeController.text.trim(),
                      'tradeName': fantasiaController.text.trim(),
                      'legalName': razaoController.text.trim(),
                      'cnpj': cnpjController.text.trim(),
                      'adminContactName': contatoNomeController.text.trim(),
                      'adminContactEmail': contatoEmailController.text.trim(),
                      'adminContactPhone': contatoTelefoneController.text.trim(),
                      if (parsedFee != null) 'platformFeePercent': parsedFee,
                      'commercialStatus': selectedCommercialStatus,
                      'commercialStatusReason': motivoComercialController.text.trim(),
                      'planPreset': selectedPlanPreset,
                      'featureFlags': selectedFeatureFlags,
                      'closingMode': selectedRegime.closingMode,
                      'closingCycleDay': selectedRegime.closingCycleDay,
                      'requireSaleReceiptPhoto': selectedRegime.requireSaleReceiptPhoto,
                      'minBookSalePriceEnabled': selectedRegime.minBookSalePriceEnabled,
                      'minBookSalePriceCents': minPriceCents,
                      'requireAdvanceSignature': selectedRegime.requireAdvanceSignature,
                      'autoDeductAdvancesOnClosing': selectedRegime.autoDeductAdvancesOnClosing,
                      'showMonthlyExtractToStaff': selectedRegime.showMonthlyExtractToStaff,
                      'enableBaseSalaryField': selectedRegime.enableBaseSalaryField,
                    },
                    stepUpToken: _stepUpToken,
                  );
                if (ctx.mounted) Navigator.of(ctx).pop();
                _carregarDados();
                if (mounted) {
                  final impacted = (resp['impactedActiveUsersCount'] is num)
                      ? (resp['impactedActiveUsersCount'] as num).toInt()
                      : 0;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        impacted > 0
                            ? 'Empresa e módulos atualizados! Atenção: $impacted usuário(s) de perfil desabilitado terão acesso bloqueado sem perder histórico.'
                            : 'Dados comerciais e módulos da empresa atualizados com sucesso!',
                      ),
                      backgroundColor: impacted > 0 ? const Color(0xFFD97706) : Colors.green,
                      duration: Duration(seconds: impacted > 0 ? 6 : 3),
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Erro ao atualizar: $e'), backgroundColor: Colors.redAccent),
                  );
                }
              }
            },
            child: const Text('Salvar Alterações'),
          ),
        ],
      ),
    ),
    );
  }

  // ── Build Principal ───────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final stepUpRemaining = _api.stepUpExpiresAt?.difference(DateTime.now()).inMinutes ?? 0;

    return Scaffold(
      backgroundColor: const Color(0xFF0D0714),
      appBar: AppBar(
        backgroundColor: const Color(0xFF160D24),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SuperAdmin • Lumora',
              style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
            ),
            Text(
              _temStepUpAtivo
                  ? '🔒 Sessão Reforçada Ativa (${stepUpRemaining > 0 ? stepUpRemaining : 1}m)'
                  : '🔓 Ações críticas pedem senha na confirmação',
              style: TextStyle(
                color: _temStepUpAtivo ? const Color(0xFFD8B4FE) : const Color(0xFF94A3B8),
                fontSize: 11,
              ),
            ),
          ],
        ),
        actions: [
          if (_temStepUpAtivo)
            IconButton(
              icon: const Icon(Icons.lock_open_rounded, color: Color(0xFFD8B4FE)),
              tooltip: 'Revogar Sessão Reforçada (10m)',
              onPressed: () async {
                await _api.ownerRevokeStepUp(stepUpToken: _api.stepUpToken);
                if (mounted) {
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Sessão reforçada revogada com sucesso.')),
                  );
                }
              },
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            tooltip: 'Atualizar',
            onPressed: _carregarDados,
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            color: const Color(0xFF160D24),
            tooltip: 'Menu Secundário',
            onSelected: (value) {
              switch (value) {
                case 'auditoria':
                  _abrirSubPagina('Auditoria Contratual', _buildTabAuditoria());
                  break;
                case 'capacidades':
                  _abrirSubPagina('Capacidades do Operador', _buildTabCapacidades());
                  break;
                case 'suporte':
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PainelProprietarioSuporteContinuidade(),
                    ),
                  );
                  break;
                case 'limpar_teste':
                  _abrirModalLimparEmpresasTeste();
                  break;
                case 'sair':
                  _confirmarESair();
                  break;
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'auditoria',
                child: Row(
                  children: [
                    Icon(Icons.history_edu_rounded, color: Color(0xFFD8B4FE), size: 18),
                    SizedBox(width: 10),
                    Text('Auditoria Contratual', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'capacidades',
                child: Row(
                  children: [
                    Icon(Icons.verified_user_rounded, color: Color(0xFF34D399), size: 18),
                    SizedBox(width: 10),
                    Text('Capacidades do Operador', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'suporte',
                child: Row(
                  children: [
                    Icon(Icons.support_agent_rounded, color: Color(0xFFA855F7), size: 18),
                    SizedBox(width: 10),
                    Text('Suporte & Continuidade', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'limpar_teste',
                child: Row(
                  children: [
                    Icon(Icons.cleaning_services_rounded, color: Color(0xFFF59E0B), size: 18),
                    SizedBox(width: 10),
                    Text('Limpar Empresas de Teste', style: TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'sair',
                child: Row(
                  children: [
                    Icon(Icons.logout_rounded, color: Colors.redAccent, size: 18),
                    SizedBox(width: 10),
                    Text('Sair do SuperAdmin', style: TextStyle(color: Colors.redAccent, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: _carregando
          ? const Center(child: CircularProgressIndicator(color: Color(0xFFA855F7)))
          : Column(
              children: [
                _buildQuickNavBar(),
                Expanded(child: _buildTabEmpresas()),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFFA855F7),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_business_rounded),
        label: const Text('Nova Empresa', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _abrirModalNovaEmpresa,
      ),
    );
  }

  void _abrirSubPagina(String titulo, Widget body) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: const Color(0xFF0D0714),
          appBar: AppBar(
            backgroundColor: const Color(0xFF160D24),
            foregroundColor: Colors.white,
            elevation: 0,
            title: Text(titulo, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
          body: body,
        ),
      ),
    );
  }

  Widget _buildQuickNavBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF160D24),
        border: Border(bottom: BorderSide(color: Color(0xFF2D1B4E), width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildQuickNavButton(
              icon: Icons.corporate_fare_rounded,
              label: 'Empresas',
              color: const Color(0xFFA855F7),
              isActive: true,
              onTap: () {},
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildQuickNavButton(
              icon: Icons.receipt_long_rounded,
              label: 'Faturamento',
              color: const Color(0xFFD8B4FE),
              isActive: false,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PainelProprietarioFaturamentoAuditoriaCustos(),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _buildQuickNavButton(
              icon: Icons.hub_rounded,
              label: 'APIs',
              color: const Color(0xFF34D399),
              isActive: false,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const PainelProprietarioIntegracoes(),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickNavButton({
    required IconData icon,
    required String label,
    required Color color,
    bool isActive = false,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: isActive ? color.withOpacity(0.22) : color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isActive ? color : color.withOpacity(0.28),
            width: isActive ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: isActive ? Colors.white : color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: isActive ? Colors.white : color,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Tab 1: Empresas ───────────────────────────────────────────────────────

  Widget _buildTabEmpresas() {
    return RefreshIndicator(
      color: const Color(0xFFA855F7),
      onRefresh: _carregarDados,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          // Barra de Busca
          TextField(
            controller: _buscaController,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Buscar por nome, razão social ou CNPJ...',
              hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
              prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFA855F7)),
              suffixIcon: _buscaController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, color: Color(0xFF94A3B8)),
                      onPressed: () {
                        _buscaController.clear();
                        _carregarDados();
                      },
                    )
                  : null,
              filled: true,
              fillColor: const Color(0xFF160D24),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF2A1B3D)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF2A1B3D)),
              ),
            ),
            onSubmitted: (_) => _carregarDados(),
          ),
          const SizedBox(height: 12),

          // Chips de Filtro
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildClassificationChip('Operacionais', 'OPERATIONAL'),
                const SizedBox(width: 8),
                _buildClassificationChip('Testes / Demo', 'TEST_DEMO'),
                const SizedBox(width: 8),
                _buildClassificationChip('Todas as Empresas', 'ALL'),
                const SizedBox(width: 16),
                Container(height: 24, width: 1, color: const Color(0xFF2A1B3D)),
                const SizedBox(width: 16),
                _buildFilterChip('Todas as Situações', 'ALL'),
                const SizedBox(width: 8),
                _buildFilterChip('Ativas', 'ACTIVE'),
                const SizedBox(width: 8),
                _buildFilterChip('Suspensas', 'SUSPENDED'),
              ],
            ),
          ),
          if (_filtroClassificacao == 'TEST_DEMO') ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF160D24),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.cleaning_services_rounded, color: Color(0xFFFBBF24), size: 20),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Limpeza segura de registros fictícios (TEST_DEMO) e revisão de legadas.',
                      style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFF59E0B),
                      foregroundColor: const Color(0xFF0D0714),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                    label: const Text(
                      'Limpar Empresas de Teste',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                    ),
                    onPressed: _abrirModalLimparEmpresasTeste,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          if (_empresas.isEmpty)
            Container(
              padding: const EdgeInsets.all(32),
              alignment: Alignment.center,
              child: const Text('Nenhuma empresa encontrada com os filtros atuais.', style: TextStyle(color: Color(0xFF94A3B8))),
            )
          else
            ..._empresas.map((empresa) => _buildEmpresaCard(empresa)),
        ],
      ),
    );
  }

  Widget _buildClassificationChip(String label, String value) {
    final isSelected = _filtroClassificacao == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: const Color(0xFFA855F7),
      backgroundColor: const Color(0xFF160D24),
      side: BorderSide(
        color: isSelected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D),
      ),
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : const Color(0xFFCBD5E1),
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
      onSelected: (_) {
        setState(() => _filtroClassificacao = value);
        _carregarDados();
      },
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final isSelected = _filtroStatus == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      selectedColor: const Color(0xFF7E22CE),
      backgroundColor: const Color(0xFF160D24),
      side: BorderSide(
        color: isSelected ? const Color(0xFFA855F7) : const Color(0xFF2A1B3D),
      ),
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : const Color(0xFFCBD5E1),
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
      onSelected: (_) {
        setState(() => _filtroStatus = value);
        _carregarDados();
      },
    );
  }

  Widget _buildSemaphoreBadge({
    required String label,
    required bool configured,
    String? status,
  }) {
    final normalized = (status ?? '').toUpperCase();
    final Color color;
    final IconData icon;
    if (!configured || normalized == 'NOT_CONFIGURED') {
      color = const Color(0xFF64748B);
      icon = Icons.circle_outlined;
    } else if (normalized == 'ERROR' || normalized == 'FAILED') {
      color = const Color(0xFFEF4444);
      icon = Icons.error_outline_rounded;
    } else if (normalized == 'CONNECTED' || normalized == 'ACTIVE') {
      color = const Color(0xFF10B981);
      icon = Icons.check_circle_rounded;
    } else {
      color = const Color(0xFFF59E0B);
      icon = Icons.schedule_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpresaCard(Map<String, dynamic> empresa) {
    final commercialStatus =
        (empresa['commercialStatus'] ?? (empresa['status'] == 'SUSPENDED' ? 'SUSPENDED' : 'ACTIVE')).toString();
    final isSuspensa = commercialStatus == 'SUSPENDED' || empresa['status'] == 'SUSPENDED';
    final isWarning = !isSuspensa && commercialStatus == 'WARNING';
    final currentRate = empresa['currentRate'];
    final feePercent = empresa['platformFeePercent'] ?? currentRate?['ratePercentage'] ?? 2.50;
    final isRateConfigured = empresa['isRateConfigured'] == true || empresa['platformFeePercent'] != null;
    final isTestDemo = empresa['isTestExample'] == true || empresa['classification'] == 'TEST_DEMO';
    final integrationsSummary = empresa['integrationsSummary'] is Map
        ? Map<String, dynamic>.from(empresa['integrationsSummary'] as Map)
        : <String, dynamic>{};
    final asaasSummary = integrationsSummary['asaas'] is Map
        ? Map<String, dynamic>.from(integrationsSummary['asaas'] as Map)
        : <String, dynamic>{};
    final geminiSummary = integrationsSummary['gemini'] is Map
        ? Map<String, dynamic>.from(integrationsSummary['gemini'] as Map)
        : <String, dynamic>{};
    final companyPixSummary = integrationsSummary['companyPix'] is Map
        ? Map<String, dynamic>.from(integrationsSummary['companyPix'] as Map)
        : <String, dynamic>{};
    final pixConfigured =
        companyPixSummary['configured'] == true ||
        integrationsSummary['pixConfigured'] == true ||
        empresa['pixConfigured'] == true;
    final asaasConfigured = asaasSummary['configured'] == true;
    final asaasEnv = (asaasSummary['environment'] ?? 'SANDBOX').toString();
    final asaasStatus = asaasSummary['connectionStatus']?.toString();
    final geminiConfigured = geminiSummary['configured'] == true;
    final geminiStatus = geminiSummary['connectionStatus']?.toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isSuspensa
              ? const Color(0xFFEF4444).withOpacity(0.55)
              : isWarning
                  ? const Color(0xFFF59E0B).withOpacity(0.55)
                  : const Color(0xFFA855F7).withOpacity(0.35),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        (empresa['tradeName']?.toString().trim().isNotEmpty == true)
                            ? empresa['tradeName'].toString()
                            : (empresa['name'] ?? '').toString(),
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                      if (empresa['tradeName']?.toString().trim().isNotEmpty == true &&
                          empresa['name'] != null &&
                          empresa['tradeName'] != empresa['name'])
                        Text(
                          'Identificação: ${empresa['name']}',
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isTestDemo) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF59E0B).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: const Text(
                          'TESTE / DEMO',
                          style: TextStyle(
                            color: Color(0xFFFBBF24),
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: isSuspensa
                            ? const Color(0xFFEF4444).withOpacity(0.15)
                            : isWarning
                                ? const Color(0xFFF59E0B).withOpacity(0.15)
                                : Colors.green.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSuspensa
                              ? const Color(0xFFEF4444)
                              : isWarning
                                  ? const Color(0xFFF59E0B)
                                  : Colors.green,
                        ),
                      ),
                      child: Text(
                        isSuspensa
                            ? 'SUSPENSA'
                            : isWarning
                                ? 'EM AVISO'
                                : 'ATIVA',
                        style: TextStyle(
                          color: isSuspensa
                              ? const Color(0xFFEF4444)
                              : isWarning
                                  ? const Color(0xFFFBBF24)
                                  : Colors.greenAccent,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (empresa['legalName'] != null)
              Text(empresa['legalName'], style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
            if (isWarning &&
                empresa['commercialStatusReason']?.toString().trim().isNotEmpty == true)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Aviso: ${empresa['commercialStatusReason']}',
                  style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11),
                ),
              ),
            const SizedBox(height: 10),

            // Semáforo Visual de APIs & Taxa
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _buildSemaphoreBadge(
                  label: asaasConfigured
                      ? (asaasEnv == 'PRODUCTION' ? 'Asaas Prod' : 'Asaas Sandbox')
                      : 'Asaas Off',
                  configured: asaasConfigured,
                  status: asaasStatus,
                ),
                _buildSemaphoreBadge(
                  label: asaasConfigured ? 'Serasa' : 'Serasa Off',
                  configured: asaasConfigured,
                  status: asaasStatus,
                ),
                _buildSemaphoreBadge(
                  label: geminiConfigured ? 'Gemini Própria' : 'Gemini Off',
                  configured: geminiConfigured,
                  status: geminiStatus,
                ),
                _buildSemaphoreBadge(
                  label: pixConfigured ? 'Pix Empresa' : 'Pix Off',
                  configured: pixConfigured,
                  status: pixConfigured ? 'ACTIVE' : 'NOT_CONFIGURED',
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFA855F7).withOpacity(0.18),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFA855F7).withOpacity(0.55)),
                  ),
                  child: Text(
                    'Taxa: ${(feePercent as num).toStringAsFixed(2)}%',
                    style: const TextStyle(
                      color: Color(0xFFD8B4FE),
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Botão explícito de Configuração de Módulos (Dark Purple) + Atalho de Admins
            Row(
              children: [
                Expanded(
                  child: Builder(
                    builder: (_) {
                      final compFlags = _extractCompanyFlags(empresa);
                      final enabledCount = compFlags.values.where((v) => v).length;
                      final preset = (empresa['planPreset']?.toString().isNotEmpty == true)
                          ? empresa['planPreset'].toString()
                          : CompanyFeaturesEngine.deducePreset(compFlags);
                      final presetText = CompanyFeaturesEngine.presetLabelPtBr(preset);
                      return Material(
                        color: const Color(0xFF24143A),
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => _abrirConfiguradorModulosDireto(empresa),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFA855F7).withOpacity(0.65),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.tune_rounded,
                                  size: 15,
                                  color: Color(0xFFC084FC),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Configurar Módulos · $presetText ($enabledCount/32)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFF3E8FF),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: Color(0xFFC084FC),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: const Color(0xFF1F1233),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => _abrirModalAdministradoresEmpresa(empresa),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0xFF38BDF8).withOpacity(0.55),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.admin_panel_settings_rounded,
                            size: 15,
                            color: Color(0xFF38BDF8),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Admins${empresa['adminsCount'] != null ? ' (${empresa['adminsCount']})' : ''}',
                            style: const TextStyle(
                              color: Color(0xFFBAE6FD),
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Informações Contratuais Compactas
            Row(
              children: [
                const Icon(Icons.person_outline_rounded, size: 14, color: Color(0xFF94A3B8)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    (empresa['primaryAdminName']?.toString().trim().isNotEmpty == true)
                        ? 'Admin: ${empresa['primaryAdminName']}'
                        : (empresa['adminContactName'] ?? 'Contato não cadastrado').toString(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  isRateConfigured ? Icons.receipt_long_rounded : Icons.warning_amber_rounded,
                  size: 13,
                  color: isRateConfigured ? const Color(0xFFD8B4FE) : const Color(0xFFFBBF24),
                ),
                const SizedBox(width: 4),
                Text(
                  isRateConfigured
                      ? 'Taxa ${(feePercent as num).toStringAsFixed(2)}%'
                      : 'Sem taxa',
                  style: TextStyle(
                    color: isRateConfigured ? const Color(0xFFD8B4FE) : const Color(0xFFFBBF24),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(Icons.people_alt_rounded, size: 14, color: Color(0xFF94A3B8)),
                const SizedBox(width: 4),
                Text('${empresa['userCount'] ?? 0}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5)),
              ],
            ),
            const SizedBox(height: 10),

            // Barra enxuta em 1 linha: Entrar Admin, APIs, Config, Excluir, Mais
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFA855F7),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.support_agent_rounded, size: 14),
                    label: const Text(
                      'Entrar Admin',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () => _acessarComoAdminSuporte(empresa),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF34D399)),
                      foregroundColor: const Color(0xFF34D399),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PainelProprietarioIntegracoes(initialCompany: empresa),
                        ),
                      );
                      if (mounted) _carregarDados();
                    },
                    child: const Text('APIs', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFA855F7)),
                      foregroundColor: const Color(0xFFD8B4FE),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () {
                      final compId = empresa['id']?.toString();
                      if (compId == null || compId.isEmpty) return;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TelaConfigOperacionalEmpresa(
                            companyId: compId,
                            companyName: (empresa['tradeName'] ?? empresa['name'] ?? '').toString(),
                            apiService: _api,
                          ),
                        ),
                      );
                    },
                    child: const Text('Config', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Excluir Empresa',
                  style: IconButton.styleFrom(
                    side: BorderSide(
                      color: const Color(0xFFEF4444).withOpacity(0.55),
                    ),
                    foregroundColor: const Color(0xFFF87171),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () => _confirmarExcluirEmpresaSuperAdmin(empresa),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Mais ações',
                  style: IconButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF475569)),
                    foregroundColor: Colors.white70,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                  onPressed: () => _abrirMenuMaisEmpresa(empresa),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _alternarClassificacaoEmpresa(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString();
    if (compId == null || compId.isEmpty) return;
    final isCurrentlyTest =
        empresa['isTestExample'] == true || empresa['classification'] == 'TEST_DEMO';
    final nextClass = isCurrentlyTest ? 'OPERATIONAL' : 'TEST_DEMO';
    try {
      await _api.updateSuperAdminCompanySettings(compId, {
        'classification': nextClass,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextClass == 'TEST_DEMO'
                ? 'Empresa marcada como Teste/Demo.'
                : 'Empresa marcada como Operacional.',
          ),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      _carregarDados();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Erro ao alterar classificação: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  void _abrirMenuMaisEmpresa(Map<String, dynamic> empresa) {
    final compId = empresa['id']?.toString() ?? '';
    final compTitle = (empresa['tradeName']?.toString().trim().isNotEmpty == true)
        ? empresa['tradeName'].toString()
        : (empresa['name'] ?? 'Empresa').toString();
    final isTestDemo =
        empresa['isTestExample'] == true || empresa['classification'] == 'TEST_DEMO';
    final commercialStatus =
        (empresa['commercialStatus'] ?? (empresa['status'] == 'SUSPENDED' ? 'SUSPENDED' : 'ACTIVE')).toString();

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF160D24),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        Widget buildOption({
          required IconData icon,
          required Color color,
          required String title,
          required String subtitle,
          required VoidCallback onTap,
        }) {
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withOpacity(0.4)),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            title: Text(
              title,
              style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              subtitle,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              onTap();
            },
          );
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 12, bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.corporate_fare_rounded, color: Color(0xFFA855F7), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Mais Ações • $compTitle',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Color(0xFF2A1B3D), height: 1),
                buildOption(
                  icon: Icons.tune_rounded,
                  color: const Color(0xFFA855F7),
                  title: 'Módulos e Funções (32 Liga/Desliga)',
                  subtitle: 'Configurar plano Completo, Vendedor Solo, Vendas Simples ou Personalizado',
                  onTap: () => _abrirConfiguradorModulosDireto(empresa),
                ),
                buildOption(
                  icon: Icons.admin_panel_settings_rounded,
                  color: const Color(0xFF38BDF8),
                  title: 'Administradores da Empresa',
                  subtitle: 'Incluir, editar nome/CPF/e-mail/senha ou remover administradores',
                  onTap: () => _abrirModalAdministradoresEmpresa(empresa),
                ),
                buildOption(
                  icon: Icons.percent_rounded,
                  color: const Color(0xFF38BDF8),
                  title: 'Ajustar Taxa Lumora',
                  subtitle: 'Definir nova vigência percentual sobre recebimentos reais',
                  onTap: () => _abrirModalConfigurarTaxa(empresa),
                ),
                buildOption(
                  icon: Icons.manage_search_rounded,
                  color: const Color(0xFFA855F7),
                  title: 'Busca IA (Eventos)',
                  subtitle: 'Configurar prompt, raio, público, duração e cache por empresa',
                  onTap: () {
                    if (compId.isEmpty) return;
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TelaConfigBuscaEventosIa(
                          companyId: compId,
                          companyName: compTitle,
                          apiService: _api,
                        ),
                      ),
                    );
                  },
                ),
                buildOption(
                  icon: Icons.receipt_long_rounded,
                  color: const Color(0xFF34D399),
                  title: 'Faturamento & Demonstrativos',
                  subtitle: 'Abrir painel de apuração mensal, custos e auditoria B2B',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const PainelProprietarioFaturamentoAuditoriaCustos(),
                      ),
                    );
                  },
                ),
                buildOption(
                  icon: Icons.swap_horiz_rounded,
                  color: const Color(0xFFF59E0B),
                  title: isTestDemo
                      ? 'Trocar Classificação para Operacional'
                      : 'Trocar Classificação para Teste/Demo',
                  subtitle: 'Atual: ${isTestDemo ? "Teste/Demo" : "Operacional"}',
                  onTap: () => _alternarClassificacaoEmpresa(empresa),
                ),
                buildOption(
                  icon: Icons.gavel_rounded,
                  color: commercialStatus == 'SUSPENDED'
                      ? const Color(0xFF10B981)
                      : const Color(0xFFF87171),
                  title: 'Governança & Status Comercial',
                  subtitle: 'Alternar entre Ativa, Em Aviso ou Suspensa (atual: $commercialStatus)',
                  onTap: () => _abrirModalStatus(empresa),
                ),
                buildOption(
                  icon: Icons.edit_rounded,
                  color: const Color(0xFFD8B4FE),
                  title: 'Editar Cadastro & Contato',
                  subtitle: 'Atualizar nome fantasia, razão social, CNPJ e responsável',
                  onTap: () => _abrirModalEditarEmpresa(empresa),
                ),
                buildOption(
                  icon: Icons.info_outline_rounded,
                  color: const Color(0xFF94A3B8),
                  title: 'Detalhes & Histórico de Vigências',
                  subtitle: 'Consultar usuários por perfil e histórico completo da taxa',
                  onTap: () => _abrirDetalhesEmpresa(compId),
                ),
                if (empresa['classification'] == 'TEST_DEMO')
                  buildOption(
                    icon: Icons.delete_forever_rounded,
                    color: const Color(0xFFEF4444),
                    title: 'Excluir Empresa (Teste)',
                    subtitle: 'Remove definitivamente este registro TEST_DEMO e seus vínculos',
                    onTap: () => _confirmarExcluirEmpresaTeste(empresa),
                  ),
                buildOption(
                  icon: Icons.delete_forever_rounded,
                  color: const Color(0xFFEF4444),
                  title: 'Excluir Empresa',
                  subtitle: 'Remove permanentemente esta empresa e seus vínculos (conta SuperAdmin preservada)',
                  onTap: () => _confirmarExcluirEmpresaSuperAdmin(empresa),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _abrirModalAdministradoresEmpresa(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString().trim() ?? '';
    if (compId.isEmpty) return;
    final compTitle = (empresa['tradeName']?.toString().trim().isNotEmpty == true)
        ? empresa['tradeName'].toString().trim()
        : (empresa['name']?.toString().trim() ?? 'Empresa');

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CompanyAdminsSheet(
        api: _api,
        companyId: compId,
        companyTitle: compTitle,
        onChanged: () {
          if (mounted) _carregarDados();
        },
      ),
    );
  }

  Future<void> _confirmarExcluirEmpresaSuperAdmin(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString().trim() ?? '';
    if (compId.isEmpty) return;

    final rawName = (empresa['name'] ?? '').toString().trim();
    final tradeName = (empresa['tradeName'] ?? '').toString().trim();
    final compDisplayName = tradeName.isNotEmpty
        ? tradeName
        : (rawName.isNotEmpty ? rawName : 'Empresa');

    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeleteCompanyConfirmDialog(
        companyDisplayName: compDisplayName,
        legalOrInternalName: rawName,
        onConfirmDelete: () => _api.deleteCompanyAsSuperAdmin(compId),
      ),
    );

    if (deleted == true && mounted) {
      setState(() {
        _empresas.removeWhere((item) => item['id']?.toString() == compId);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Empresa "$compDisplayName" excluída permanentemente.'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      _carregarDados();
    }
  }

  Future<void> _confirmarExcluirEmpresaTeste(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString() ?? '';
    final compName = (empresa['tradeName'] ?? empresa['name'] ?? 'Empresa Teste').toString();
    if (compId.isEmpty || empresa['classification'] != 'TEST_DEMO') return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.redAccent.withOpacity(0.55)),
        ),
        title: const Row(
          children: [
            Icon(Icons.delete_forever_rounded, color: Colors.redAccent),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Excluir Empresa TEST_DEMO',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ],
        ),
        content: Text(
          'Confirma a exclusão definitiva de "$compName"? Todos os dados fictícios vinculados a esta empresa de teste serão removidos permanentemente.',
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir Definitivamente'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final authed = await _garantirStepUpAuth('Exclusão definitiva de empresa TEST_DEMO ($compName)');
    if (!authed || !mounted) return;

    try {
      await _api.deleteTestDemoCompany(compId, stepUpToken: _stepUpToken);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Empresa de teste "$compName" excluída com auditoria.'),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      _carregarDados();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao excluir: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  Future<void> _abrirModalLimparEmpresasTeste() async {
    bool carregando = true;
    String? erro;
    List<Map<String, dynamic>> readyList = [];
    List<Map<String, dynamic>> legacyList = [];
    final Set<String> selectedIds = {};
    bool executando = false;

    Future<void> loadPreview(StateSetter setModalState) async {
      setModalState(() {
        carregando = true;
        erro = null;
      });
      try {
        final res = await _api.getTestDemoCleanupPreview();
        final rRaw = (res['readyToPurge'] as List?) ?? [];
        final lRaw = (res['legacyOperationalCandidates'] as List?) ?? [];
        readyList = rRaw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        legacyList = lRaw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        selectedIds
          ..clear()
          ..addAll(readyList.map((e) => e['id'].toString()));
        setModalState(() => carregando = false);
      } catch (e) {
        setModalState(() {
          erro = e.toString().replaceFirst('Exception: ', '');
          carregando = false;
        });
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setModalState) {
          if (carregando && erro == null && readyList.isEmpty && legacyList.isEmpty) {
            Future.microtask(() => loadPreview(setModalState));
          }
          return AlertDialog(
            backgroundColor: const Color(0xFF160D24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.5)),
            ),
            title: const Row(
              children: [
                Icon(Icons.cleaning_services_rounded, color: Color(0xFFF59E0B)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Limpar Empresas de Teste',
                    style: TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              child: carregando
                  ? const SizedBox(
                      height: 160,
                      child: Center(child: CircularProgressIndicator(color: Color(0xFFA855F7))),
                    )
                  : erro != null
                      ? Text(erro!, style: const TextStyle(color: Colors.redAccent, fontSize: 13))
                      : SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Prontas para exclusão (TEST_DEMO: ${readyList.length})',
                                style: const TextStyle(
                                  color: Color(0xFFD8B4FE),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 6),
                              if (readyList.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 12),
                                  child: Text(
                                    'Nenhuma empresa TEST_DEMO pronta para expurgo.',
                                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                                  ),
                                )
                              else
                                ...readyList.map((c) {
                                  final cid = c['id'].toString();
                                  final counts = (c['counts'] as Map?) ?? {};
                                  final checked = selectedIds.contains(cid);
                                  return CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    activeColor: const Color(0xFFEF4444),
                                    value: checked,
                                    onChanged: executando
                                        ? null
                                        : (v) => setModalState(() {
                                              if (v == true) {
                                                selectedIds.add(cid);
                                              } else {
                                                selectedIds.remove(cid);
                                              }
                                            }),
                                    title: Text(
                                      c['tradeName']?.toString().trim().isNotEmpty == true
                                          ? '${c['tradeName']} (${c['name']})'
                                          : c['name'].toString(),
                                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                                    ),
                                    subtitle: Text(
                                      '${counts['users'] ?? 0} usu. • ${counts['clients'] ?? 0} fichas • ${counts['sales'] ?? 0} vendas • ${counts['creditAgreements'] ?? 0} carnês',
                                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                                    ),
                                  );
                                }),
                              const Divider(color: Color(0xFF2A1B3D), height: 22),
                              Text(
                                'Candidatas Legadas (OPERATIONAL com nome de teste: ${legacyList.length})',
                                style: const TextStyle(
                                  color: Color(0xFFFBBF24),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Protegidas contra exclusão automática. Reclassifique manualmente para TEST_DEMO apenas se confirmar que são fictícias.',
                                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                              ),
                              const SizedBox(height: 8),
                              if (legacyList.isEmpty)
                                const Text(
                                  'Nenhuma candidata legada pendente.',
                                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                                )
                              else
                                ...legacyList.map((c) {
                                  final cid = c['id'].toString();
                                  final counts = (c['counts'] as Map?) ?? {};
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0D0714),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.4)),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                c['name'].toString(),
                                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                              ),
                                              Text(
                                                '${counts['users'] ?? 0} usu. • ${counts['clients'] ?? 0} fichas • ${counts['sales'] ?? 0} vendas',
                                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10.5),
                                              ),
                                            ],
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: executando
                                              ? null
                                              : () async {
                                                  await _api.updateSuperAdminCompanySettings(cid, {
                                                    'classification': 'TEST_DEMO',
                                                  });
                                                  await loadPreview(setModalState);
                                                },
                                          child: const Text(
                                            'Tornar TEST_DEMO',
                                            style: TextStyle(color: Color(0xFFFBBF24), fontSize: 11, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                            ],
                          ),
                        ),
            ),
            actions: [
              TextButton(
                onPressed: executando ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Fechar', style: TextStyle(color: Color(0xFF94A3B8))),
              ),
              if (!carregando && selectedIds.isNotEmpty)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444),
                    foregroundColor: Colors.white,
                  ),
                  icon: executando
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.delete_forever_rounded, size: 16),
                  label: Text('Excluir Selecionadas (${selectedIds.length})'),
                  onPressed: executando
                      ? null
                      : () async {
                          final authed = await _garantirStepUpAuth(
                            'Exclusão definitiva em lote de ${selectedIds.length} empresa(s) TEST_DEMO',
                          );
                          if (!authed) return;
                          setModalState(() => executando = true);
                          try {
                            final out = await _api.purgeTestDemoCompanies(
                              selectedIds.toList(),
                              stepUpToken: _api.stepUpToken,
                            );
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _carregarDados();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '${out['purgedCount'] ?? selectedIds.length} empresa(s) TEST_DEMO excluída(s) com segurança.',
                                  ),
                                  backgroundColor: const Color(0xFF10B981),
                                ),
                              );
                            }
                          } catch (e) {
                            setModalState(() => executando = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Erro no expurgo: $e'), backgroundColor: Colors.redAccent),
                              );
                            }
                          }
                        },
                ),
            ],
          );
        },
      ),
    );
  }

  // ── Tab 2: Auditoria ──────────────────────────────────────────────────────

  Widget _buildTabAuditoria() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Trilha de Auditoria Contratual Sanitizada',
          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        const Text(
          'Registro imutável de alterações contratuais, criação de empresas, ajustes de taxa e suspensões.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF160D24),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF2D1B4E)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  'Ocultar eventos de testes/fictícios',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
              ),
              Switch(
                value: _ocultarTestesAuditoria,
                activeColor: const Color(0xFFA855F7),
                onChanged: (val) {
                  setState(() => _ocultarTestesAuditoria = val);
                  _carregarDados();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_logsAuditoria.isEmpty)
          const Center(child: Text('Nenhum log registrado até o momento.', style: TextStyle(color: Color(0xFF94A3B8))))
        else
          ..._logsAuditoria.map((log) {
            final isTestEvent = log['isTestExample'] == true;

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF160D24),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isTestEvent
                      ? const Color(0xFFF59E0B).withOpacity(0.4)
                      : const Color(0xFF2D1B4E),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFA855F7).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              log['action'] ?? '',
                              style: const TextStyle(color: Color(0xFFD8B4FE), fontWeight: FontWeight.bold, fontSize: 11),
                            ),
                          ),
                          if (isTestEvent) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B).withOpacity(0.15),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.5)),
                              ),
                              child: const Text(
                                'TESTE',
                                style: TextStyle(color: Color(0xFFFBBF24), fontSize: 9, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        log['createdAt'] != null ? _dateTimeFormat.format(DateTime.parse(log['createdAt'])) : '',
                        style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('Empresa: ${log['companyName'] ?? "Plataforma"}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                  Text('Autor: ${log['authorName'] ?? ""}', style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                  if (log['reason'] != null)
                    Text('Motivo: ${log['reason']}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ── Tab 3: Capacidades ────────────────────────────────────────────────────

  Widget _buildTabCapacidades() {
    final caps = (_perfilProprietario?['capabilities'] as List?) ?? [];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Capacidades do Operador na Central',
          style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        const Text(
          'Acesso granular segregado por responsabilidade na plataforma Lumora.',
          style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
        ),
        const SizedBox(height: 16),

        _buildCapabilityCard(
          title: 'Gestão de Contratos e Empresas',
          code: 'CONTRACT_MANAGEMENT',
          desc: 'Cadastro de empresas, configuração de taxas do Lumora com vigência e suspensão auditável.',
          isGranted: caps.contains('CONTRACT_MANAGEMENT'),
        ),
        _buildCapabilityCard(
          title: 'Financeiro da Plataforma',
          code: 'PLATFORM_FINANCE',
          desc: 'Consulta de faturamento, apuração da remuneração e demonstrativos agregados (Bloco 3).',
          isGranted: caps.contains('PLATFORM_FINANCE'),
        ),
        _buildCapabilityCard(
          title: 'Configuração de Integrações & APIs',
          code: 'INTEGRATION_CONFIG',
          desc: 'Gestão de credenciais, provedores de IA, mensageria e catálogos (Bloco 2).',
          isGranted: caps.contains('INTEGRATION_CONFIG'),
        ),
        _buildCapabilityCard(
          title: 'Suporte Técnico e Diagnóstico',
          code: 'TECHNICAL_SUPPORT',
          desc: 'Atendimento a chamados, logs sanitizados e status operacional (Bloco 4).',
          isGranted: caps.contains('TECHNICAL_SUPPORT'),
        ),
      ],
    );
  }

  Widget _buildCapabilityCard({
    required String title,
    required String code,
    required String desc,
    required bool isGranted,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF160D24),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isGranted ? const Color(0xFFA855F7).withOpacity(0.45) : const Color(0xFF2D1B4E),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isGranted ? Icons.check_circle_rounded : Icons.cancel_outlined,
            color: isGranted ? const Color(0xFFA855F7) : const Color(0xFF64748B),
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isGranted ? Colors.green.withOpacity(0.2) : Colors.grey.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        isGranted ? 'CONCEDIDO' : 'NÃO ATRIBUÍDO',
                        style: TextStyle(color: isGranted ? Colors.greenAccent : Colors.grey, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(desc, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeleteCompanyConfirmDialog extends StatefulWidget {
  final String companyDisplayName;
  final String legalOrInternalName;
  final Future<Map<String, dynamic>> Function() onConfirmDelete;

  const _DeleteCompanyConfirmDialog({
    required this.companyDisplayName,
    required this.legalOrInternalName,
    required this.onConfirmDelete,
  });

  @override
  State<_DeleteCompanyConfirmDialog> createState() =>
      _DeleteCompanyConfirmDialogState();
}

class _DeleteCompanyConfirmDialogState extends State<_DeleteCompanyConfirmDialog> {
  final TextEditingController _confirmController = TextEditingController();
  bool _submitting = false;

  bool get _isConfirmationValid {
    final typed = _confirmController.text.trim();
    if (typed.isEmpty) return false;
    if (typed == 'EXCLUIR') return true;
    if (typed == widget.companyDisplayName.trim()) return true;
    if (widget.legalOrInternalName.trim().isNotEmpty &&
        typed == widget.legalOrInternalName.trim()) {
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _handleDelete() async {
    if (!_isConfirmationValid || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onConfirmDelete();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      final cleanError = e.toString().replaceFirst('Exception: ', '').trim();
      Navigator.of(context).pop(false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleanError.isNotEmpty
                ? 'Erro ao excluir empresa: $cleanError'
                : 'Erro ao excluir empresa.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF160D24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.redAccent.withOpacity(0.55)),
      ),
      title: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444), size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Excluir Empresa Permanentemente',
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0D0714),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFFEF4444).withOpacity(0.45),
                ),
              ),
              child: Text(
                'Atenção: esta ação é permanente e apaga usuários, fichas, lotes, vendas e registros vinculados exclusivamente à empresa "${widget.companyDisplayName}". A sua conta SuperAdmin permanece 100% preservada.',
                style: const TextStyle(
                  color: Color(0xFFFCA5A5),
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Para confirmar, digite "${widget.companyDisplayName}" ou a palavra EXCLUIR:',
              style: const TextStyle(
                color: Color(0xFFCBD5E1),
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _confirmController,
              enabled: !_submitting,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Digite EXCLUIR ou o nome exato da empresa',
                hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                filled: true,
                fillColor: const Color(0xFF0D0714),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: const Color(0xFFA855F7).withOpacity(0.45),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: Color(0xFFA855F7),
                    width: 1.5,
                  ),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text(
            'Cancelar',
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFDC2626),
            disabledBackgroundColor: const Color(0xFF3F1D2B),
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white38,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: (_isConfirmationValid && !_submitting) ? _handleDelete : null,
          icon: _submitting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.delete_forever_rounded, size: 17),
          label: Text(
            _submitting ? 'Excluindo...' : 'Excluir Permanentemente',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

class _CompanyAdminsSheet extends StatefulWidget {
  final ApiService api;
  final String companyId;
  final String companyTitle;
  final VoidCallback onChanged;

  const _CompanyAdminsSheet({
    required this.api,
    required this.companyId,
    required this.companyTitle,
    required this.onChanged,
  });

  @override
  State<_CompanyAdminsSheet> createState() => _CompanyAdminsSheetState();
}

class _CompanyAdminsSheetState extends State<_CompanyAdminsSheet> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _admins = [];

  @override
  void initState() {
    super.initState();
    _loadAdmins();
  }

  Future<void> _loadAdmins() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await widget.api.getCompanyAdmins(widget.companyId);
      final rawList = resp['admins'];
      final list = rawList is List
          ? rawList.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _admins = list;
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

  Future<void> _openAdminForm({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: existing?['name']?.toString() ?? '');
    final cpfCtrl = TextEditingController(text: existing?['cpf']?.toString() ?? '');
    final emailCtrl = TextEditingController(text: existing?['email']?.toString() ?? '');
    final passwordCtrl = TextEditingController();
    bool obscure = true;
    bool isActive = existing?['isActive'] != false;
    bool saving = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF160D24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: const Color(0xFFA855F7).withOpacity(0.45)),
          ),
          title: Row(
            children: [
              Icon(
                isEdit ? Icons.edit_rounded : Icons.person_add_alt_1_rounded,
                color: const Color(0xFFA855F7),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isEdit ? 'Editar Administrador' : 'Novo Administrador',
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  enabled: !saving,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Nome de Exibição *',
                    labelStyle: TextStyle(color: Color(0xFFD8B4FE)),
                  ),
                ),
                TextField(
                  controller: cpfCtrl,
                  enabled: !saving,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'CPF (Login) *',
                    hintText: 'Somente números (11 dígitos)',
                    hintStyle: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                  ),
                ),
                TextField(
                  controller: emailCtrl,
                  enabled: !saving,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'E-mail de Login (Opcional)',
                    labelStyle: TextStyle(color: Color(0xFF94A3B8)),
                  ),
                ),
                TextField(
                  controller: passwordCtrl,
                  enabled: !saving,
                  obscureText: obscure,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: isEdit
                        ? 'Nova Senha (deixe vazio p/ manter)'
                        : 'Senha Inicial (mín. 6 caracteres) *',
                    labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                    suffixIcon: IconButton(
                      icon: Icon(
                        obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        color: const Color(0xFFD8B4FE),
                        size: 18,
                      ),
                      onPressed: () => setDialogState(() => obscure = !obscure),
                    ),
                  ),
                ),
                if (isEdit) ...[
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFF10B981),
                    title: const Text(
                      'Acesso Ativo',
                      style: TextStyle(color: Colors.white, fontSize: 13.5),
                    ),
                    subtitle: Text(
                      isActive
                          ? 'Administrador pode fazer login normalmente'
                          : 'Acesso suspenso',
                      style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                    ),
                    value: isActive,
                    onChanged: saving
                        ? null
                        : (v) => setDialogState(() => isActive = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(dCtx).pop(false),
              child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFA855F7),
                foregroundColor: Colors.white,
              ),
              onPressed: saving
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final cpfDigits = cpfCtrl.text.replaceAll(RegExp(r'\D'), '');
                      final email = emailCtrl.text.trim();
                      final password = passwordCtrl.text;

                      if (name.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Informe o nome do administrador.'),
                            backgroundColor: Colors.orangeAccent,
                          ),
                        );
                        return;
                      }
                      if (cpfDigits.length != 11) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Informe um CPF válido (11 dígitos).'),
                            backgroundColor: Colors.orangeAccent,
                          ),
                        );
                        return;
                      }
                      if (!isEdit && password.trim().length < 6) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('A senha deve ter no mínimo 6 caracteres.'),
                            backgroundColor: Colors.orangeAccent,
                          ),
                        );
                        return;
                      }
                      if (isEdit && password.isNotEmpty && password.trim().length < 6) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('A nova senha deve ter no mínimo 6 caracteres.'),
                            backgroundColor: Colors.orangeAccent,
                          ),
                        );
                        return;
                      }

                      setDialogState(() => saving = true);
                      try {
                        if (isEdit) {
                          final payload = <String, dynamic>{
                            'name': name,
                            'cpf': cpfDigits,
                            'email': email.isEmpty ? null : email,
                            'isActive': isActive,
                            if (password.trim().isNotEmpty) 'password': password,
                          };
                          await widget.api.updateCompanyAdmin(
                            widget.companyId,
                            existing['id'].toString(),
                            payload,
                          );
                        } else {
                          final payload = <String, dynamic>{
                            'name': name,
                            'cpf': cpfDigits,
                            if (email.isNotEmpty) 'email': email,
                            'password': password,
                          };
                          await widget.api.createCompanyAdmin(
                            widget.companyId,
                            payload,
                          );
                        }
                        if (dCtx.mounted) Navigator.of(dCtx).pop(true);
                      } catch (e) {
                        setDialogState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e.toString().replaceFirst('Exception: ', '')),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Salvando...' : (isEdit ? 'Salvar' : 'Criar Admin')),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isEdit
                ? 'Administrador atualizado com sucesso!'
                : 'Administrador criado com sucesso!',
          ),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      widget.onChanged();
      await _loadAdmins();
    }
  }

  Future<void> _deleteAdmin(Map<String, dynamic> admin) async {
    final adminId = admin['id']?.toString() ?? '';
    final adminName = (admin['name'] ?? 'Administrador').toString();
    if (adminId.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        backgroundColor: const Color(0xFF160D24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.redAccent.withOpacity(0.5)),
        ),
        title: const Text(
          'Remover Administrador',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: Text(
          'Deseja excluir o administrador "$adminName"?\n\nSe houver histórico financeiro ou auditoria vinculado a este usuário, ele será desativado de forma segura.',
          style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: Color(0xFF94A3B8))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    try {
      final resp = await widget.api.deleteCompanyAdmin(widget.companyId, adminId);
      final msg = resp['message']?.toString().trim();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (msg != null && msg.isNotEmpty)
                ? msg
                : 'Administrador removido com sucesso.',
          ),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
      widget.onChanged();
      await _loadAdmins();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.82;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: const BoxDecoration(
        color: Color(0xFF160D24),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: Color(0xFFA855F7), width: 1.5)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.admin_panel_settings_rounded,
                    color: Color(0xFFA855F7),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Administradores da Empresa',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          widget.companyTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFD8B4FE),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFA855F7),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () => _openAdminForm(),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text(
                      'Novo Admin',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(color: Color(0xFF2A1B3D), height: 1),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(color: Color(0xFFA855F7)),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton(
                      onPressed: _loadAdmins,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              )
            else if (_admins.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Icon(
                      Icons.person_off_outlined,
                      color: Color(0xFF64748B),
                      size: 36,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Nenhum administrador cadastrado para esta empresa.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFA855F7),
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _openAdminForm(),
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                      label: const Text('Cadastrar Primeiro Admin'),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(14),
                  itemCount: _admins.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final adm = _admins[idx];
                    final isActive = adm['isActive'] != false;
                    final email = (adm['email'] ?? '').toString().trim();
                    final cpf = (adm['cpf'] ?? '').toString().trim();
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D0714),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isActive
                              ? const Color(0xFFA855F7).withOpacity(0.35)
                              : const Color(0xFF475569),
                        ),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: isActive
                                ? const Color(0xFFA855F7).withOpacity(0.22)
                                : const Color(0xFF334155),
                            child: Icon(
                              Icons.person_rounded,
                              size: 18,
                              color: isActive
                                  ? const Color(0xFFD8B4FE)
                                  : const Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        (adm['name'] ?? 'Sem nome').toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isActive
                                            ? const Color(0xFF10B981).withOpacity(0.18)
                                            : const Color(0xFFEF4444).withOpacity(0.18),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        isActive ? 'Ativo' : 'Inativo',
                                        style: TextStyle(
                                          color: isActive
                                              ? const Color(0xFF34D399)
                                              : const Color(0xFFF87171),
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'CPF: ${cpf.isNotEmpty ? cpf : '—'}${email.isNotEmpty ? ' · $email' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Editar administrador',
                            icon: const Icon(
                              Icons.edit_rounded,
                              size: 18,
                              color: Color(0xFFD8B4FE),
                            ),
                            onPressed: () => _openAdminForm(existing: adm),
                          ),
                          IconButton(
                            tooltip: 'Excluir ou desativar administrador',
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: Color(0xFFF87171),
                            ),
                            onPressed: () => _deleteAdmin(adm),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
