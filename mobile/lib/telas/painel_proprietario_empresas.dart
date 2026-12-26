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
  String? _loggedCompanyId;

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
      final prefs = await SharedPreferences.getInstance();
      final resolvedOwnCompanyId =
          (perfil['companyId'] ?? perfil['user']?['companyId'] ?? prefs.getString('company_id'))
              ?.toString()
              .trim();

      if (!mounted) return;
      setState(() {
        _perfilProprietario = perfil;
        _loggedCompanyId =
            (resolvedOwnCompanyId != null && resolvedOwnCompanyId.isNotEmpty)
                ? resolvedOwnCompanyId
                : null;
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

  bool _isOwnSuperAdminCompany(Map<String, dynamic> empresa) {
    final compId = empresa['id']?.toString().trim() ?? '';
    if (compId.isEmpty) return false;
    if (empresa['isCurrentUserCompany'] == true || empresa['isOwnCompany'] == true) {
      return true;
    }
    final ownId = _loggedCompanyId?.trim() ?? '';
    return ownId.isNotEmpty && ownId == compId;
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

      // Limpa cache da empresa anterior e aplica imediatamente as flags da empresa alvo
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
          await CompanyFeaturesProvider.instance.applyFromPayload({
            'planPreset': empresa['planPreset']?.toString() ??
                CompanyFeaturesEngine.deducePreset(fallbackFlags),
            'companyFeatures': fallbackFlags,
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
    String selectedCommercialStatus = 'ACTIVE';
    String selectedClassification = 'OPERATIONAL';
    String selectedPlanPreset = 'FULL';
    Map<String, bool> selectedFeatureFlags = CompanyFeaturesEngine.fullPresetFlags;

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
                      });
                    }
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

                final authed = await _garantirStepUpAuth('Cadastro de nova empresa contratante');
                if (!authed || !mounted) return;

                try {
                  final taxa = double.tryParse(taxaInicialController.text.replaceAll(',', '.')) ?? 2.5;
                  await _api.createOwnerCompany({
                    'name': nomeController.text.trim(),
                    'tradeName': fantasiaController.text.trim(),
                    'legalName': razaoController.text.trim(),
                    'cnpj': cnpjController.text.trim(),
                    'adminContactName': contatoNomeController.text.trim(),
                    'adminContactEmail': contatoEmailController.text.trim(),
                    'adminContactPhone': contatoTelefoneController.text.trim(),
                    'initialRatePercentage': taxa,
                    'platformFeePercent': taxa,
                    'classification': selectedClassification,
                    'commercialStatus': selectedCommercialStatus,
                    'commercialStatusReason': justificativaController.text.trim(),
                    'initialRateReason': justificativaController.text.trim(),
                    'planPreset': selectedPlanPreset,
                    'featureFlags': selectedFeatureFlags,
                  }, stepUpToken: _stepUpToken);

                  if (ctx.mounted) Navigator.of(ctx).pop();
                  _carregarDados();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Empresa cadastrada com sucesso!'), backgroundColor: Colors.green),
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
                      });
                    }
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
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => _abrirConfiguradorModulosDireto(empresa),
                  child: Builder(
                    builder: (_) {
                      final compFlags = _extractCompanyFlags(empresa);
                      final enabledCount = compFlags.values.where((v) => v).length;
                      final preset = (empresa['planPreset']?.toString().isNotEmpty == true)
                          ? empresa['planPreset'].toString()
                          : CompanyFeaturesEngine.deducePreset(compFlags);
                      final presetText = CompanyFeaturesEngine.presetLabelPtBr(preset);
                      final isSolo = compFlags['funcionariosEquipes'] != true;
                      final badgeColor = isSolo
                          ? const Color(0xFF38BDF8)
                          : (preset == 'FULL'
                              ? const Color(0xFF10B981)
                              : const Color(0xFFF59E0B));
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: badgeColor.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: badgeColor.withOpacity(0.55)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.tune_rounded, size: 11, color: badgeColor),
                            const SizedBox(width: 4),
                            Text(
                              '$presetText · $enabledCount/32',
                              style: TextStyle(
                                color: badgeColor,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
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
            const SizedBox(height: 8),

            // Informações Contratuais Compactas
            Row(
              children: [
                const Icon(Icons.person_outline_rounded, size: 14, color: Color(0xFF94A3B8)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    empresa['adminContactName'] ?? 'Contato não cadastrado',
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

            // Barra enxuta em 1 linha: Entrar Admin, APIs, Config, Mais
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
                  tooltip: _isOwnSuperAdminCompany(empresa)
                      ? 'Empresa vinculada ao SuperAdmin logado (exclusão bloqueada)'
                      : 'Excluir Empresa',
                  style: IconButton.styleFrom(
                    side: BorderSide(
                      color: _isOwnSuperAdminCompany(empresa)
                          ? const Color(0xFF334155)
                          : const Color(0xFFEF4444).withOpacity(0.55),
                    ),
                    foregroundColor: _isOwnSuperAdminCompany(empresa)
                        ? const Color(0xFF475569)
                        : const Color(0xFFF87171),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: _isOwnSuperAdminCompany(empresa)
                      ? null
                      : () => _confirmarExcluirEmpresaSuperAdmin(empresa),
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
                Builder(
                  builder: (_) {
                    final isOwnCompany = _isOwnSuperAdminCompany(empresa);
                    return buildOption(
                      icon: isOwnCompany
                          ? Icons.lock_outline_rounded
                          : Icons.delete_forever_rounded,
                      color: isOwnCompany
                          ? const Color(0xFF64748B)
                          : const Color(0xFFEF4444),
                      title: isOwnCompany
                          ? 'Excluir Empresa (Bloqueada)'
                          : 'Excluir Empresa',
                      subtitle: isOwnCompany
                          ? 'Empresa vinculada ao SuperAdmin logado não pode ser excluída'
                          : 'Remove permanentemente esta empresa e todos os vínculos no servidor',
                      onTap: () {
                        if (isOwnCompany) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Não é possível excluir a própria empresa vinculada ao SuperAdmin logado.',
                              ),
                              backgroundColor: Colors.orangeAccent,
                            ),
                          );
                          return;
                        }
                        _confirmarExcluirEmpresaSuperAdmin(empresa);
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmarExcluirEmpresaSuperAdmin(Map<String, dynamic> empresa) async {
    final compId = empresa['id']?.toString().trim() ?? '';
    if (compId.isEmpty) return;

    if (_isOwnSuperAdminCompany(empresa)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Não é possível excluir a própria empresa vinculada ao SuperAdmin logado.',
          ),
          backgroundColor: Colors.orangeAccent,
        ),
      );
      return;
    }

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
                'Atenção: esta ação é permanente e apaga usuários, fichas, lotes, vendas e registros vinculados exclusivamente à empresa "${widget.companyDisplayName}".',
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
