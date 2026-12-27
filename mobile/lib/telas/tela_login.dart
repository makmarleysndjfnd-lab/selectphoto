import 'dart:async';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import '../config/app_config.dart';
import '../servicos/servico_api.dart';
import '../servicos/servico_cofre_login.dart';
import '../servicos/servico_sincronizacao.dart';
import '../provedores/provedor_funcionalidades_empresa.dart';
import 'tela_inicial.dart';
import 'painel_proprietario_empresas.dart';
import 'painel_admin.dart';
import 'painel_vendedor.dart';
import 'painel_fotografo.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../widgets/led_button.dart';


// ── Mock credentials ──────────────────────────────────────────────────────────
// vendedor@teste.com   / 123456  → SELLER
// fotografo@teste.com  / 123456  → PHOTOGRAPHER
// admin@teste.com      / 123456  → ADMIN
// ─────────────────────────────────────────────────────────────────────────────

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  // ignore: library_private_types_in_public_api
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with TickerProviderStateMixin {
  final _cpfController = TextEditingController();
  final _passwordController = TextEditingController();
  final _loginVault = LoginVaultService();
  List<SavedLoginAccount> _savedAccounts = [];
  bool _rememberAccount = true;
  bool _isLoading = false;
  bool _obscurePassword = true;

  late AnimationController _animController;
  late AnimationController _logoAnimController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;

  Widget _getScreenForRole(String role) {
    if (role == 'SUPER_ADMIN') {
      return const PainelProprietarioEmpresas();
    } else if (role == 'ADMIN' || role == 'COMPANY_ADMIN') {
      return const AdminDashboard();
    } else if (role == 'SELLER' || role == 'SELLER_MANAGER') {
      return const SellerDashboard();
    } else if (role == 'PHOTOGRAPHER') {
      return const PhotographerDashboard();
    }
    return HomeScreen(role: role);
  }

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _logoAnimController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4), // 4 seconds per rotation
    );
    _fadeAnim =
        CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _slideAnim =
        Tween<Offset>(begin: const Offset(0, 0.15), end: Offset.zero).animate(
            CurvedAnimation(parent: _animController, curve: Curves.easeOut));
    _animController.forward();
    _logoAnimController.repeat(); // Loop the rotation

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSavedAccounts();
      _checkAutoLogin();
      _checkForUpdates();
    });
  }

  Future<void> _loadSavedAccounts() async {
    final items = await _loginVault.loadAccounts();
    if (!mounted) return;
    setState(() {
      _savedAccounts = items;
    });
  }

  void _applySavedAccount(SavedLoginAccount account) {
    setState(() {
      _cpfController.text = account.identifier;
      _passwordController.text = account.password;
      _rememberAccount = true;
    });
  }

  Future<void> _removeSavedAccount(SavedLoginAccount account) async {
    await _loginVault.removeAccount(account.identifier);
    await _loadSavedAccounts();
  }

  Future<void> _checkAutoLogin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      final role = prefs.getString('user_role');
      final savedCpf = prefs.getString('user_cpf');

      if (savedCpf != null && savedCpf.isNotEmpty) {
        _cpfController.text = savedCpf;
      }

      if (token != null && token.isNotEmpty && role != null && role.isNotEmpty) {
        final LocalAuthentication auth = LocalAuthentication();
        final bool canAuthenticateWithBiometrics = await auth.canCheckBiometrics;
        final bool canAuthenticate = canAuthenticateWithBiometrics || await auth.isDeviceSupported();

        bool authenticated = false;

        if (canAuthenticate) {
          try {
            authenticated = await auth.authenticate(
              localizedReason: 'Autentique para acessar o Lumora',
              options: const AuthenticationOptions(
                stickyAuth: true,
                biometricOnly: false,
              ),
            );
          } catch (e) {
            authenticated = false;
          }
        }

        if (!mounted) return;

        if (authenticated) {
          final apiService = Provider.of<ApiService>(context, listen: false);
          apiService.setToken(token);
          final isValid = await apiService.revalidateSession();
          if (isValid && mounted) {
            try {
              final syncService = Provider.of<SyncService>(context, listen: false);
              unawaited(syncService.sendDeviceTelemetry(force: true));
            } catch (_) {}
            Navigator.of(context).pushReplacement(
              PageRouteBuilder(
                pageBuilder: (_, __, ___) => _getScreenForRole(role),
                transitionsBuilder: (_, anim, __, child) =>
                    FadeTransition(opacity: anim, child: child),
                transitionDuration: const Duration(milliseconds: 300),
              ),
            );
          } else {
            apiService.clearToken();
            await prefs.remove('jwt_token');
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _checkForUpdates() async {
    if (!mounted) return;
    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      if (apiService.baseUrl.trim().isEmpty) return;
      final versionInfo = await apiService.getAppVersion();
      
      final latestVersion = versionInfo['version']?.toString();
      final latestBuildNumber = versionInfo['buildNumber'];
      final downloadUrl = versionInfo['downloadUrl']?.toString();

      if (AppConfig.shouldPromptUpdate(
        remoteVersion: latestVersion,
        remoteBuildNumber: latestBuildNumber,
        downloadUrl: downloadUrl,
      )) {
        if (mounted && latestVersion != null && downloadUrl != null) {
          _showUpdateDialog(latestVersion, downloadUrl, versionInfo['mandatory'] ?? false);
        }
      }
    } catch (_) {
      // Ignora falhas de rede na checagem silenciosa de versão
    }
  }

  void _showUpdateDialog(String newVersion, String url, bool mandatory) {
    showDialog(
      context: context,
      barrierDismissible: !mandatory,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1B2A4A),
        title: const Text('Nova Atualização Disponível!', style: TextStyle(color: Colors.white)),
        content: Text('A versão $newVersion do aplicativo está pronta para ser baixada.', style: const TextStyle(color: Colors.white70)),
        actions: [
          if (!mandatory)
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Depois', style: TextStyle(color: Colors.grey)),
            ),
          LedButton(
            style: LedButton.styleFrom(backgroundColor: const Color(0xFF4FC3F7)),
            onPressed: () async {
              final uri = Uri.parse(url);
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            child: const Text('Baixar Agora', style: TextStyle(color: Colors.white)),
          )
        ],
      ),
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    _logoAnimController.dispose();
    _cpfController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _login() async {
    final cpf = _cpfController.text.trim();
    final password = _passwordController.text.trim();

    if (cpf.isEmpty || password.isEmpty) {
      _showError('Preencha CPF ou e-mail e senha.');
      return;
    }

    setState(() => _isLoading = true);

    String? role;
    bool disconnectedPreviousDevice = false;
    String? sessionNotice;
    try {
      final apiService = Provider.of<ApiService>(context, listen: false);
      final response = await apiService.login(cpf, password);
      
      final token = response['token']?.toString();
      final user = response['user'];
      role = user?['role']?.toString();
      disconnectedPreviousDevice = response['disconnectedPreviousDevice'] == true;
      sessionNotice = response['sessionNotice']?.toString();

      if (token == null || token.trim().isEmpty) {
        throw Exception('Token não retornado pelo servidor.');
      }

      // Sinaliza ao Android/Google Autofill para oferecer salvar/atualizar credencial
      TextInput.finishAutofillContext(shouldSave: true);

      if (_rememberAccount) {
        await _loginVault.saveAccount(
          identifier: cpf,
          password: password,
          displayName: user?['name']?.toString(),
          role: role,
        );
      }

      // Disponibiliza o token imediatamente em memória
      apiService.setToken(token.trim());
      await CompanyFeaturesProvider.instance.applyFromPayload(response);
      final dynamicCompanyName =
          (user?['companyName'] ?? user?['companyTradeName'])?.toString();
      apiService.setCompanyDisplayName(dynamicCompanyName);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jwt_token', token.trim());
      if (role != null && role.isNotEmpty) {
        await prefs.setString('user_role', role);
      }
      await prefs.setString('user_cpf', cpf);
      if (user?['id'] != null) {
        await prefs.setString('user_id', user['id'].toString());
      }
      if (user?['name'] != null) {
        await prefs.setString('user_name', user['name'].toString());
      }
      if (user?['companyId'] != null) {
        await prefs.setString('company_id', user['companyId'].toString());
      }
      if (dynamicCompanyName != null &&
          dynamicCompanyName.trim().isNotEmpty &&
          dynamicCompanyName.trim() != 'Select Photo Default') {
        await prefs.setString('company_name', dynamicCompanyName.trim());
      }
      if (user?['photographerCode'] != null) {
        await prefs.setString('photographer_code', user['photographerCode'].toString());
      }
      
      try {
        final fcmToken = await FirebaseMessaging.instance.getToken();
        if (fcmToken != null) {
          await apiService.updateFcmToken(fcmToken);
        }
      } catch (_) {}

      try {
        final syncService = Provider.of<SyncService>(context, listen: false);
        unawaited(syncService.sendDeviceTelemetry(force: true));
      } catch (_) {}
      
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showError(e.toString().replaceAll('Exception: ', ''));
      return;
    }

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (role == null) {
      _showError('Credenciais inválidas.');
      return;
    }

    if (disconnectedPreviousDevice) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1A2535),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.phonelink_erase_rounded, color: Color(0xFF00E5FF)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Aparelho Anterior Desconectado',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Text(
            sessionNotice ??
                'Este login estava conectado em outro aparelho e foi desconectado automaticamente do aparelho anterior.',
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00E5FF),
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Continuar', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    }

    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => _getScreenForRole(role!),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
        transitionDuration: const Duration(milliseconds: 500),
      ),
    );
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFFE53935),
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0D1B2A), Color(0xFF1B2A4A), Color(0xFF0D3B6E)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding:
                  const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: FadeTransition(
                opacity: _fadeAnim,
                child: SlideTransition(
                  position: _slideAnim,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Logo
                      Center(
                        child: SizedBox(
                          width: 200,
                          height: 140,
                          child: Image.asset(
                            'assets/images/logo_hiper.jpeg',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                      const Text(
                        'Lumora System',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Acesse sua conta para continuar',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Color(0xFF90CAF9), fontSize: 14),
                      ),
                      const SizedBox(height: 48),

                      // Card
                      Container(
                        padding: const EdgeInsets.all(28),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.07),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                              color: Colors.white.withOpacity(0.12),
                              width: 1),
                        ),
                        child: AutofillGroup(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_savedAccounts.isNotEmpty) ...[
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.key_rounded,
                                      size: 15,
                                      color: Color(0xFF90CAF9),
                                    ),
                                    const SizedBox(width: 6),
                                    const Text(
                                      'Contas salvas neste aparelho',
                                      style: TextStyle(
                                        color: Color(0xFF90CAF9),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: _savedAccounts.map((acc) {
                                    final title = acc.displayName.isNotEmpty
                                        ? acc.displayName
                                        : LoginVaultService.maskIdentifier(
                                            acc.identifier);
                                    final roleBadge =
                                        LoginVaultService.formatRoleLabel(
                                            acc.role);
                                    return InputChip(
                                      backgroundColor:
                                          Colors.white.withOpacity(0.10),
                                      side: BorderSide(
                                        color: const Color(0xFF4FC3F7)
                                            .withOpacity(0.35),
                                      ),
                                      avatar: const CircleAvatar(
                                        backgroundColor: Color(0xFF0288D1),
                                        child: Icon(
                                          Icons.person,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                      label: Text(
                                        '$title · $roleBadge',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      deleteIcon: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: Colors.white70,
                                      ),
                                      onPressed: _isLoading
                                          ? null
                                          : () => _applySavedAccount(acc),
                                      onDeleted: _isLoading
                                          ? null
                                          : () => _removeSavedAccount(acc),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 16),
                              ],
                              _buildField(
                                controller: _cpfController,
                                label: 'CPF ou E-mail',
                                icon: Icons.person_outline,
                                keyboardType: TextInputType.emailAddress,
                                autofillHints: const [
                                  AutofillHints.username,
                                  AutofillHints.email,
                                ],
                                textInputAction: TextInputAction.next,
                              ),
                              const SizedBox(height: 16),
                              _buildField(
                                controller: _passwordController,
                                label: 'Senha',
                                icon: Icons.lock_outline_rounded,
                                obscure: _obscurePassword,
                                autofillHints: const [AutofillHints.password],
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) {
                                  if (!_isLoading) _login();
                                },
                                suffixIcon: IconButton(
                                  icon: Icon(
                                    _obscurePassword
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined,
                                    color: const Color(0xFF90CAF9),
                                    size: 20,
                                  ),
                                  onPressed: () => setState(() =>
                                      _obscurePassword = !_obscurePassword),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _isLoading
                                          ? null
                                          : () => setState(() =>
                                              _rememberAccount =
                                                  !_rememberAccount),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 6),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            SizedBox(
                                              width: 22,
                                              height: 22,
                                              child: Checkbox(
                                                value: _rememberAccount,
                                                activeColor:
                                                    const Color(0xFF4FC3F7),
                                                checkColor:
                                                    const Color(0xFF0D1B2A),
                                                side: const BorderSide(
                                                    color: Color(0xFF90CAF9)),
                                                onChanged: _isLoading
                                                    ? null
                                                    : (v) => setState(() =>
                                                        _rememberAccount =
                                                            v ?? true),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            const Flexible(
                                              child: Text(
                                                'Salvar acesso seguro',
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.white70,
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed:
                                        _isLoading ? null : _abrirRecuperacao,
                                    child: const Text(
                                      'Esqueci minha senha',
                                      style:
                                          TextStyle(color: Color(0xFF90CAF9)),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              _buildLoginButton(),
                              const SizedBox(height: 16),
                              const Center(
                                child: Text(
                                  'v${AppConfig.fullVersion}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white38,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    bool obscure = false,
    Widget? suffixIcon,
    List<TextInputFormatter>? inputFormatters,
    int? maxLength,
    Iterable<String>? autofillHints,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      maxLength: maxLength,
      autofillHints: autofillHints,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      enableSuggestions: !obscure,
      autocorrect: false,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFF90CAF9)),
        prefixIcon: Icon(icon, color: const Color(0xFF4FC3F7), size: 20),
        suffixIcon: suffixIcon,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide:
              BorderSide(color: Colors.white.withOpacity(0.2), width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide:
              const BorderSide(color: Color(0xFF4FC3F7), width: 1.5),
        ),
        filled: true,
        fillColor: Colors.white.withOpacity(0.06),
      ),
    );
  }

  Future<void> _abrirRecuperacao() async {
    try {
      final baseUrl = context.read<ApiService>().baseUrl;
      final base = Uri.parse(AppConfig.validateUrl(baseUrl));
      final recoveryUrl = base.replace(
        pathSegments: [
          ...base.pathSegments.where((segment) => segment.isNotEmpty),
          'auth',
          'recuperar-senha',
        ],
        query: '',
        fragment: '',
      );
      if (await launchUrl(recoveryUrl, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {
      // O navegador ou a configuração do servidor podem estar indisponíveis.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir a recuperação de senha.')),
    );
  }

  Widget _buildLoginButton() {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          colors: [Color(0xFF0288D1), Color(0xFF4FC3F7)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0288D1).withOpacity(0.4),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: LedButton(
        onPressed: _isLoading ? null : _login,
        style: LedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
        child: _isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2.5),
              )
            : const Text(
                'ENTRAR',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 1.5,
                ),
              ),
      ),
    );
  }

  // _loginHint removed
}
