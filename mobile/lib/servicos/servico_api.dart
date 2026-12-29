import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';

/// Exceção estruturada que preserva o status HTTP, código de erro da API e detalhes do payload
class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? errorCode;
  final dynamic details;

  const ApiException({
    required this.message,
    this.statusCode,
    this.errorCode,
    this.details,
  });

  bool get isRevocationOrExpiration =>
      statusCode == 401 ||
      errorCode == 'SUPPORT_GRANT_REVOKED' ||
      errorCode == 'SUPPORT_GRANT_EXPIRED' ||
      errorCode == 'SUPPORT_SESSION_EXPIRED';

  bool get isScopeForbidden =>
      statusCode == 403 &&
      (errorCode == 'SUPPORT_ACTION_FORBIDDEN' ||
          errorCode == 'SUPPORT_READ_ONLY_MUTATION_FORBIDDEN');

  @override
  String toString() => message;
}

class ApiRequestException implements Exception {
  final String message;
  final bool retryable;

  const ApiRequestException(this.message, {required this.retryable});

  @override
  String toString() => message;
}

class ApiService {
  late Dio _dio;
  String _baseUrl = AppConfig.serverUrl;
  String? _token;
  String? _companyDisplayName;
  bool _isIsolatedSession = false;
  String? _stepUpToken;
  DateTime? _stepUpExpiresAt;
  Map<String, dynamic>? lastBuyerConfirmation;

  String? get stepUpToken => hasValidStepUpSession ? _stepUpToken : null;
  DateTime? get stepUpExpiresAt => hasValidStepUpSession ? _stepUpExpiresAt : null;

  bool get hasValidStepUpSession =>
      _stepUpToken != null &&
      _stepUpToken!.isNotEmpty &&
      _stepUpExpiresAt != null &&
      _stepUpExpiresAt!.isAfter(DateTime.now().add(const Duration(seconds: 5)));

  void setStepUpSession(String? token, {DateTime? expiresAt}) {
    final clean = token?.trim();
    if (clean == null || clean.isEmpty) {
      clearStepUpSession();
      return;
    }
    _stepUpToken = clean;
    _stepUpExpiresAt = expiresAt ?? DateTime.now().add(const Duration(minutes: 10));
  }

  void clearStepUpSession() {
    _stepUpToken = null;
    _stepUpExpiresAt = null;
  }

  String? get companyDisplayName {
    final v = _companyDisplayName?.trim();
    if (v == null || v.isEmpty || v == 'Select Photo Default') return null;
    return v;
  }

  void setCompanyDisplayName(String? name) {
    final cleaned = name?.trim();
    if (cleaned == null || cleaned.isEmpty || cleaned == 'Select Photo Default') {
      return;
    }
    _companyDisplayName = cleaned;
  }

  static ApiService? _mockInstance;
  static void Function(String message)? onSessionReplacedByOtherDevice;
  static void Function(Map<String, dynamic> payload)? onCompanyFeaturesUpdated;
  static void Function()? onCompanyFeaturesCleared;

  @visibleForTesting
  static void setMockInstance(ApiService? mock) {
    _mockInstance = mock;
  }

  // Singleton pattern for easy global access (optional, but good for backward compatibility)
  static final ApiService _instance = ApiService._internal();
  factory ApiService({String? customBaseUrl}) {
    if (_mockInstance != null) return _mockInstance!;
    if (customBaseUrl != null) {
      _instance.updateBaseUrl(customBaseUrl);
    }
    return _instance;
  }

  ApiService._internal() {
    _initDio();
  }

  @visibleForTesting
  ApiService.testInstance() {
    _baseUrl = 'http://localhost:3000/api';
    _initDio();
  }

  Dio get dio => _dio;

  /// Construtor de sessão isolada (utilizado exclusivamente pelo suporte técnico temporário).
  /// Mantém o token efêmero estritamente na memória volátil (RAM), sem gravar em SharedPreferences.
  ApiService.isolated({required String token, String? customBaseUrl}) {
    _token = token;
    _isIsolatedSession = true;
    if (customBaseUrl != null && customBaseUrl.isNotEmpty) {
      _baseUrl = customBaseUrl;
    }
    _initDio();
  }
  String get baseUrl => _baseUrl;

  /// Resolve URL de mídia (comprovantes, fotos de perfil, assinaturas) dinamicamente a partir do servidor configurado
  static String resolveMediaUrl(String? url, {String? customBaseUrl}) {
    if (url == null || url.trim().isEmpty) return '';
    if (url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('data:')) {
      return url;
    }
    String serverBase = customBaseUrl ??
        (_instance._baseUrl.isNotEmpty
            ? _instance._baseUrl
            : AppConfig.serverUrl);
    if (serverBase.endsWith('/api')) {
      serverBase = serverBase.substring(0, serverBase.length - 4);
    }
    if (serverBase.endsWith('/')) {
      serverBase = serverBase.substring(0, serverBase.length - 1);
    }
    final cleanPath = url.startsWith('/') ? url : '/$url';
    return '$serverBase$cleanPath';
  }

  /// Retorna o token atual em memória
  String? get currentToken => _token;

  /// Retorna os headers de autenticação síncronos a partir do token em memória
  Map<String, String> get currentAuthHeaders {
    if (_token != null && _token!.isNotEmpty) {
      return {'Authorization': 'Bearer $_token'};
    }
    return {};
  }

  /// Retorna os cabeçalhos de autenticação para NetworkImage e requisições HTTP seguras
  Future<Map<String, String>> get authHeaders async {
    if (_isIsolatedSession) {
      if (_token != null && _token!.isNotEmpty) {
        return {'Authorization': 'Bearer $_token'};
      }
      return {};
    }
    final token = _token ??
        (await SharedPreferences.getInstance()).getString('jwt_token');
    if (token != null && token.isNotEmpty) {
      return {'Authorization': 'Bearer $token'};
    }
    return {};
  }

  void _initDio() {
    _dio = Dio(BaseOptions(
      baseUrl: _baseUrl,
      headers: {
        'Content-Type': 'application/json',
        'Bypass-Tunnel-Reminder': 'true',
        'User-Agent': 'selectphoto-mobile/1.0.3'
      },
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 60),
      sendTimeout: const Duration(seconds: 30),
    ));

    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) async {
        // Trava estrita de segurança: valida se a baseUrl é permitida no ambiente
        if (options.baseUrl.trim().isEmpty &&
            !options.path.startsWith('http')) {
          return handler.reject(
            DioException(
              requestOptions: options,
              error: StateError(
                '🛑 ERRO CRÍTICO: SERVER_URL não configurada.',
              ),
              type: DioExceptionType.cancel,
            ),
          );
        }

        // Em release, assegura que a requisição está direcionada ao host oficial autorizado
        if (kReleaseMode) {
          final targetUrl = options.path.startsWith('http')
              ? options.path
              : '${options.baseUrl}/${options.path}';
          final uri = Uri.tryParse(targetUrl);
          if (uri != null &&
              uri.hasAuthority &&
              uri.host != AppConfig.authorizedProductionHost) {
            return handler.reject(
              DioException(
                requestOptions: options,
                error: StateError(
                    '🛑 SEGURANÇA: Requisição para host não autorizado bloqueada em release.'),
                type: DioExceptionType.cancel,
              ),
            );
          }
        }

        if (_isIsolatedSession) {
          if (_token != null && _token!.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $_token';
          } else {
            return handler.reject(
              DioException(
                requestOptions: options,
                error: StateError(
                  '🛑 SESSÃO TÉCNICA EXPIRADA OU REVOGADA: token efêmero indisponível.',
                ),
                type: DioExceptionType.cancel,
                response: Response(
                  requestOptions: options,
                  statusCode: 401,
                  data: {
                    'error': 'SUPPORT_SESSION_EXPIRED',
                    'message': 'Sessão técnica expirada ou revogada.',
                  },
                ),
              ),
            );
          }
        } else if (_token != null) {
          options.headers['Authorization'] = 'Bearer $_token';
        } else {
          final prefs = await SharedPreferences.getInstance();
          final token = prefs.getString('jwt_token');
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
        }
        if (hasValidStepUpSession && !options.headers.containsKey('X-Step-Up-Token')) {
          options.headers['X-Step-Up-Token'] = _stepUpToken;
        }
        return handler.next(options);
      },
      onError: (DioException error, handler) async {
        if (error.response?.statusCode == 403 &&
            error.response?.data is Map &&
            error.response?.data['error'] == 'STEP_UP_AUTH_REQUIRED') {
          clearStepUpSession();
        }
        if (error.response?.statusCode == 401) {
          // Token expirado ou inválido: limpa o token em memória e SharedPreferences
          _token = null;
          try {
            final prefs = await SharedPreferences.getInstance();
            if (!_isIsolatedSession) {
              await prefs.remove('jwt_token');
            }
          } catch (_) {}

          final respData = error.response?.data;
          if (!_isIsolatedSession &&
              respData is Map &&
              respData['code'] == 'SESSION_REPLACED_BY_OTHER_DEVICE') {
            final msg = respData['error']?.toString() ??
                'Sua conta foi conectada em outro aparelho e esta sessão foi encerrada.';
            onSessionReplacedByOtherDevice?.call(msg);
          }
        }
        return handler.next(error);
      },
    ));
  }

  void updateBaseUrl(String newUrl) {
    final validated = AppConfig.validateUrl(newUrl);
    _baseUrl = validated;
    _dio.options.baseUrl = validated;
  }

  void setToken(String? token) {
    if (token == null || token.trim().isEmpty) {
      _token = null;
    } else {
      _token = token.trim();
    }
  }

  void clearToken() {
    final prevToken = _token;
    _token = null;
    _companyDisplayName = null;
    clearStepUpSession();
    if (!_isIsolatedSession) {
      if (prevToken != null && prevToken.isNotEmpty) {
        _dio
            .post(
              '/auth/logout',
              options: Options(headers: {'Authorization': 'Bearer $prevToken'}),
            )
            .catchError((_) => Response(requestOptions: RequestOptions(path: '/auth/logout')));
      }
      SharedPreferences.getInstance().then((prefs) {
        prefs.remove('jwt_token');
        prefs.remove('company_name');
        prefs.remove('company_id');
      }).catchError((_) {});
      onCompanyFeaturesCleared?.call();
    }
  }

  /// Revalida a sessão atual com o servidor backend (verifica inclusive Login Duplo)
  Future<bool> revalidateSession() async {
    if (_token == null || _token!.isEmpty) return false;
    try {
      final res = await _dio.get('/auth/session');
      if (res.statusCode == 200 && res.data is Map) {
        final dataMap = Map<String, dynamic>.from(res.data as Map);
        final companyName =
            (dataMap['companyName'] ?? dataMap['companyTradeName'])?.toString();
        setCompanyDisplayName(companyName);
        if (companyDisplayName != null) {
          SharedPreferences.getInstance().then((prefs) {
            prefs.setString('company_name', companyDisplayName!);
          }).catchError((_) {});
        }
        if (!_isIsolatedSession) {
          onCompanyFeaturesUpdated?.call(dataMap);
        }
      }
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Verifica silenciosamente se a sessão atual continua ativa ou se foi substituída por outro aparelho
  Future<void> checkActiveSessionHeartbeat() async {
    if (_isIsolatedSession || _token == null || _token!.isEmpty) return;
    try {
      final res = await _dio.get('/auth/session');
      if (res.statusCode == 200 && res.data is Map) {
        final dataMap = Map<String, dynamic>.from(res.data as Map);
        final companyName =
            (dataMap['companyName'] ?? dataMap['companyTradeName'])?.toString();
        setCompanyDisplayName(companyName);
        onCompanyFeaturesUpdated?.call(dataMap);
      }
    } catch (_) {
      // Se retornar 401 SESSION_REPLACED_BY_OTHER_DEVICE, o interceptor do Dio já dispara onSessionReplacedByOtherDevice
    }
  }

  // Auth endpoints
  String _extractError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return 'Tempo limite de conexão esgotado. Verifique sua conexão e tente novamente.';
    }

    if (e.type == DioExceptionType.connectionError ||
        e.message?.contains('SocketException') == true ||
        e.message?.contains('Failed host lookup') == true ||
        e.message?.contains('Connection refused') == true) {
      return 'Sem conexão com a internet ou servidor inacessível.';
    }

    if (e.type == DioExceptionType.cancel) {
      if (e.error is StateError) {
        return (e.error as StateError).message;
      }
      return 'Requisição cancelada.';
    }

    final statusCode = e.response?.statusCode;
    final data = e.response?.data;
    String? apiMsg;
    if (data is Map && data['error'] != null) {
      apiMsg = data['error'].toString();
    }

    if (statusCode == 400) {
      return apiMsg ?? 'Dados da requisição inválidos.';
    }
    if (statusCode == 401) {
      if (apiMsg != null) {
        if (apiMsg.contains('Invalid credentials')) {
          return 'CPF ou senha incorretos.';
        }
        if (apiMsg.contains('User is inactive')) {
          return 'Usuário inativo. Entre em contato com a administração.';
        }
        if (apiMsg.contains('Company account is inactive') ||
            apiMsg.contains('Company account is missing')) {
          return 'Conta da empresa inativa. Entre em contato com a administração.';
        }
      }
      return apiMsg ?? 'Sessão expirada. Faça login novamente.';
    }
    if (statusCode == 403) {
      if (apiMsg != null && apiMsg.contains('Company account is inactive')) {
        return 'Conta da empresa inativa. Entre em contato com a administração.';
      }
      return apiMsg ?? 'Acesso não autorizado para esta operação.';
    }
    final supportCode = (data is Map && data['supportCode'] != null)
        ? data['supportCode'].toString()
        : null;

    if (statusCode == 503) {
      if (supportCode != null && supportCode.isNotEmpty) {
        return apiMsg != null
            ? '$apiMsg (Código de suporte: $supportCode)'
            : 'Armazenamento temporariamente indisponível. (Código de suporte: $supportCode)';
      }
      return apiMsg ??
          'Serviço temporariamente indisponível. Tente novamente mais tarde.';
    }
    if (statusCode != null && statusCode >= 500) {
      if (supportCode != null && supportCode.isNotEmpty) {
        return 'Servidor temporariamente indisponível. (Código de suporte: $supportCode)';
      }
      return 'Servidor temporariamente indisponível. Tente novamente mais tarde.';
    }

    if (supportCode != null && supportCode.isNotEmpty && apiMsg != null) {
      return '$apiMsg (Código de suporte: $supportCode)';
    }

    return apiMsg ?? 'Falha na comunicação com o servidor.';
  }

  bool _isRetryable(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError) {
      return true;
    }
    final statusCode = e.response?.statusCode;
    return statusCode == 408 ||
        statusCode == 429 ||
        (statusCode != null && statusCode >= 500);
  }

  Future<Map<String, dynamic>> login(String cpf, String password) async {
    try {
      String? deviceId;
      try {
        final prefs = await SharedPreferences.getInstance();
        deviceId = prefs.getString('device_installation_id');
        if (deviceId == null || deviceId.isEmpty) {
          deviceId =
              'dev_${DateTime.now().microsecondsSinceEpoch}_${cpf.hashCode.abs()}';
          await prefs.setString('device_installation_id', deviceId);
        }
      } catch (_) {}

      final response = await _dio.post('/auth/login', data: {
        'cpf': cpf,
        'password': password,
        if (deviceId != null) 'deviceId': deviceId,
      });
      final dataMap = Map<String, dynamic>.from(response.data as Map);
      if (!_isIsolatedSession) {
        onCompanyFeaturesUpdated?.call(dataMap);
      }
      return dataMap;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Get Client by Ficha (QR Code)
  Future<Map<String, dynamic>> getClientBySequence(
      String sequenceNumber) async {
    try {
      final response = await _dio.get('/clients/ficha/$sequenceNumber');
      return response.data;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Assign seller to a book or rebolo
  Future<void> assignSeller(String sequenceNumber, String sellerId) async {
    try {
      await _dio.post('/clients/assign-seller',
          data: {'sequenceNumber': sequenceNumber, 'sellerId': sellerId});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Get rebolos (clientes com nao-venda e sem venda)
  Future<List<dynamic>> getRebolos() async {
    try {
      final response = await _dio.get('/clients/rebolos');
      return response.data;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Get users from the same company for stock transfer
  Future<List<dynamic>> getCompanyUsers() async {
    try {
      final response = await _dio.get('/users/company');
      return response.data;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Request stock transfer (covers or books)
  Future<void> requestStockTransfer(
      String recipientId, String type, int quantity) async {
    try {
      await _dio.post('/stock/request-transfer', data: {
        'recipientId': recipientId,
        'itemType': type,
        'quantity': quantity
      });
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Sync Offline Clients
  Future<Map<String, dynamic>> syncClients(
      List<Map<String, dynamic>> clientsData,
      {String? idempotencyKey}) async {
    try {
      final response = await _dio.post(
        '/clients/sync',
        data: {
          'clients': clientsData,
          if (idempotencyKey != null && idempotencyKey.isNotEmpty)
            'idempotencyKey': idempotencyKey,
        },
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
      if (response.data is Map<String, dynamic>) {
        return response.data as Map<String, dynamic>;
      }
      return {'success': true, 'raw': response.data};
    } on DioException catch (e) {
      throw ApiRequestException(
        _extractError(e),
        retryable: _isRetryable(e),
      );
    }
  }

  // Get All Clients
  Future<List<dynamic>> getAllClients({
    bool activeBookOnly = false,
    int? limit,
    int? skip,
  }) async {
    try {
      final queryParams = <String, dynamic>{
        if (activeBookOnly) 'activeBookOnly': 'true',
        if (limit != null && limit > 0) 'limit': limit,
        if (skip != null && skip >= 0) 'skip': skip,
      };
      final response = await _dio.get(
        '/clients',
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      return response.data;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> adminEditClient(
      String clientId, Map<String, dynamic> fields) async {
    try {
      final response =
          await _dio.patch('/clients/$clientId/admin-edit', data: fields);
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> moveClient(
    String clientId, {
    String? targetBatchId,
    bool includeBatchTarget = false,
    String? targetSellerId,
    bool includeSellerTarget = false,
    String? reason,
  }) async {
    try {
      final Map<String, dynamic> payload = {};
      if (includeBatchTarget) payload['targetBatchId'] = targetBatchId;
      if (includeSellerTarget) payload['targetSellerId'] = targetSellerId;
      if (reason != null && reason.trim().isNotEmpty) {
        payload['reason'] = reason.trim();
      }
      final response = await _dio.post('/clients/$clientId/move', data: payload);
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> deleteIncompleteClient(String clientId,
      {String? reason}) async {
    try {
      final response = await _dio.delete(
        '/clients/$clientId',
        data: reason != null && reason.trim().isNotEmpty
            ? {'reason': reason.trim()}
            : null,
      );
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getReboloSettings() async {
    try {
      final response = await _dio.get('/clients/rebolo-settings');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateReboloValidityDays(int days,
      {String? reason}) async {
    try {
      final response = await _dio.patch('/clients/rebolo-settings', data: {
        'reboloValidityDays': days,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Confirm arrival from gráfica — moves AWAITING_RELEASE → IN_STOCK
  Future<Map<String, dynamic>> confirmGrafica({
    String? city,
    String? eventName,
    List<String>? clientIds,
  }) async {
    try {
      final Map<String, dynamic> data = {};
      if (city != null) data['city'] = city;
      if (eventName != null) data['eventName'] = eventName;
      if (clientIds != null) data['clientIds'] = clientIds;

      final response = await _dio.put('/clients/confirm-grafica', data: data);
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Get clients by city and optional bookStatus
  Future<List<dynamic>> getClientsByCity(String city,
      {String? bookStatus}) async {
    try {
      final Map<String, dynamic> params = {'city': city};
      if (bookStatus != null) params['bookStatus'] = bookStatus;
      final response =
          await _dio.get('/clients/by-city', queryParameters: params);
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Batch assign a list of client IDs to a seller
  Future<Map<String, dynamic>> batchAssignSeller(
      List<String> clientIds, String assignedSellerId) async {
    try {
      final response = await _dio.patch('/clients/batch-assign', data: {
        'clientIds': clientIds,
        'assignedSellerId': assignedSellerId,
      });
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Sales
  Future<List<dynamic>> getSalesHistory({
    DateTime? startDate,
    DateTime? endDate,
    String? search,
    String? sellerId,
    String? city,
    String? batchId,
    String? paymentMethod,
    int? limit,
    int? skip,
  }) async {
    try {
      final queryParams = <String, dynamic>{};
      if (startDate != null) {
        queryParams['startDate'] = startDate.toIso8601String().split('T')[0];
      }
      if (endDate != null) {
        queryParams['endDate'] = endDate.toIso8601String().split('T')[0];
      }
      if (search != null && search.trim().isNotEmpty) {
        queryParams['search'] = search.trim();
      }
      if (sellerId != null && sellerId.trim().isNotEmpty) {
        queryParams['sellerId'] = sellerId.trim();
      }
      if (city != null && city.trim().isNotEmpty) {
        queryParams['city'] = city.trim();
      }
      if (batchId != null && batchId.trim().isNotEmpty) {
        queryParams['batchId'] = batchId.trim();
      }
      if (paymentMethod != null && paymentMethod.trim().isNotEmpty) {
        queryParams['paymentMethod'] = paymentMethod.trim();
      }
      if (limit != null && limit > 0) {
        queryParams['limit'] = limit;
      }
      if (skip != null && skip >= 0) {
        queryParams['skip'] = skip;
      }
      final response = await _dio.get(
        '/sales/history',
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> startBookBatchSession({
    required String batchId,
    required String eventName,
    String? city,
  }) async {
    try {
      final response = await _dio.post('/books/session/start', data: {
        'batchId': batchId,
        'eventName': eventName,
        if (city != null) 'city': city,
      });
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<String> registerSale(
    Map<String, dynamic> saleData, {
    String? idempotencyKey,
  }) async {
    try {
      final cleanPayload = Map<String, dynamic>.from(saleData)
        ..remove('pendingReceiptPath')
        ..remove('pendingSheetPhotoPath')
        ..remove('receiptExempt');
      if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
        cleanPayload['idempotencyKey'] = idempotencyKey;
      }
      final response = await _dio.post(
        '/sales',
        data: cleanPayload,
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
      if (response.data is Map && response.data['buyerConfirmation'] != null) {
        lastBuyerConfirmation =
            Map<String, dynamic>.from(response.data['buyerConfirmation']);
      } else {
        lastBuyerConfirmation = null;
      }
      return response.data['id'].toString();
    } on DioException catch (e) {
      throw ApiRequestException(
        _extractError(e),
        retryable: _isRetryable(e),
      );
    }
  }

  Future<Map<String, dynamic>> getBuyerConfirmation(String saleId) async {
    try {
      final response = await _dio.get('/sales/$saleId/buyer-confirmation');
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao consultar conferência');
    }
  }

  Future<Map<String, dynamic>> reissueBuyerConfirmation(String saleId) async {
    try {
      final response =
          await _dio.post('/sales/$saleId/buyer-confirmation/reissue');
      final data = Map<String, dynamic>.from(response.data);
      if (data['alreadyResponded'] != true && data['confirmationUrl'] != null) {
        lastBuyerConfirmation = data;
      }
      return data;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao gerar QR Code de validação');
    }
  }

  Future<Map<String, dynamic>> skipBuyerConfirmation(
    String saleId, {
    String reason = 'CLIENT_REFUSED',
    String? notes,
  }) async {
    try {
      final response = await _dio.post('/sales/$saleId/buyer-confirmation/skip',
          data: {'reason': reason, if (notes != null) 'notes': notes});
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao pular convite de conferência');
    }
  }

  Future<Map<String, dynamic>> resolveBuyerConfirmationReview(
    String saleId, {
    required String resolutionNotes,
    String action = 'RESOLVED_NOTES_ONLY',
    int? divergenceDeductionCents,
    bool? sellerBlocked,
    String? sellerBlockedReason,
  }) async {
    try {
      final response = await _dio.post(
          '/sales/$saleId/buyer-confirmation/resolve',
          data: {
            'resolutionNotes': resolutionNotes,
            'action': action,
            if (divergenceDeductionCents != null)
              'divergenceDeductionCents': divergenceDeductionCents,
            if (sellerBlocked != null) 'sellerBlocked': sellerBlocked,
            if (sellerBlockedReason != null)
              'sellerBlockedReason': sellerBlockedReason,
          });
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao concluir revisão');
    }
  }

  Future<Map<String, dynamic>> listBuyerConfirmationsReview({
    String? status,
    String? batchId,
    String? sellerId,
    bool? hasDivergence,
    bool? isSkipped,
    String? groupBy,
    bool? todayOnly,
    String? date,
  }) async {
    try {
      final response = await _dio.get('/sales/buyer-confirmations/review',
          queryParameters: {
            if (status != null) 'status': status,
            if (batchId != null) 'batchId': batchId,
            if (sellerId != null) 'sellerId': sellerId,
            if (hasDivergence != null) 'hasDivergence': hasDivergence.toString(),
            if (isSkipped != null) 'isSkipped': isSkipped.toString(),
            if (groupBy != null) 'groupBy': groupBy,
            if (todayOnly == true) 'todayOnly': 'true',
            if (date != null && date.isNotEmpty) 'date': date,
          });
      return Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao listar revisões');
    }
  }

  Future<String> registerSaleWithReceipt(
      Map<String, dynamic> saleData, String filePath,
      {String? sheetPhotoPath, String? idempotencyKey}) async {
    try {
      final fields = <String, dynamic>{};
      for (final entry in saleData.entries) {
        if (entry.key == 'pendingReceiptPath' ||
            entry.key == 'pendingSheetPhotoPath' ||
            entry.value == null) continue;
        if (entry.value is List || entry.value is Map) {
          fields[entry.key] = jsonEncode(entry.value);
        } else {
          fields[entry.key] = entry.value.toString();
        }
      }
      if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
        fields['idempotencyKey'] = idempotencyKey;
      }
      fields['receipt'] = await MultipartFile.fromFile(filePath);
      if (sheetPhotoPath != null && sheetPhotoPath.trim().isNotEmpty) {
        fields['sheetPhoto'] = await MultipartFile.fromFile(sheetPhotoPath);
      }
      final response = await _dio.post(
        '/sales/with-receipt',
        data: FormData.fromMap(fields),
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
      if (response.data is Map && response.data['buyerConfirmation'] != null) {
        lastBuyerConfirmation =
            Map<String, dynamic>.from(response.data['buyerConfirmation']);
      } else {
        lastBuyerConfirmation = null;
      }
      return response.data['id'].toString();
    } on DioException catch (e) {
      throw ApiRequestException(
        _extractError(e),
        retryable: _isRetryable(e),
      );
    }
  }

  // Sales & Costs (Finance)
  Future<void> editCost(String id, Map<String, dynamic> data) async {
    try {
      await _dio.put('/finance/costs/$id', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao editar custo');
    }
  }

  Future<void> editSale(String id, Map<String, dynamic> data) async {
    try {
      await _dio.put('/finance/sales/$id', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao editar venda');
    }
  }

  Future<void> uploadSaleReceipt(String saleId, String filePath,
      {String? idempotencyKey}) async {
    try {
      final formData = FormData.fromMap({
        'receipt': await MultipartFile.fromFile(filePath),
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotencyKey': idempotencyKey,
      });
      await _dio.post(
        '/sales/$saleId/receipt',
        data: formData,
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
    } on DioException catch (e) {
      throw ApiRequestException(_extractError(e), retryable: _isRetryable(e));
    }
  }

  // Non-Sales
  Future<void> registerNonSale(Map<String, dynamic> nonSaleData,
      {String? idempotencyKey}) async {
    try {
      final payload = idempotencyKey != null && idempotencyKey.isNotEmpty
          ? {...nonSaleData, 'idempotencyKey': idempotencyKey}
          : nonSaleData;
      await _dio.post(
        '/sales/non-sale',
        data: payload,
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
    } on DioException catch (e) {
      throw ApiRequestException(_extractError(e), retryable: _isRetryable(e));
    }
  }

  // Appointments
  Future<Map<String, dynamic>> registerAppointment(
      Map<String, dynamic> appointmentData,
      {String? idempotencyKey}) async {
    try {
      final payload = idempotencyKey != null && idempotencyKey.isNotEmpty
          ? {...appointmentData, 'idempotencyKey': idempotencyKey}
          : appointmentData;
      final response = await _dio.post(
        '/sales/appointments',
        data: payload,
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
      return response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
    } on DioException catch (e) {
      throw ApiRequestException(_extractError(e), retryable: _isRetryable(e));
    }
  }

  Future<List<dynamic>> getTravelVirginBooks() async {
    try {
      final response = await _dio.get('/books/travel-virgin');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> createTravelBookBatch({
    required List<String> clientIds,
    String? batchName,
    String? city,
    String? targetSellerId,
    String? reason,
  }) async {
    try {
      final response = await _dio.post('/books/travel-batch', data: {
        'clientIds': clientIds,
        if (batchName != null && batchName.trim().isNotEmpty)
          'batchName': batchName.trim(),
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (targetSellerId != null && targetSellerId.trim().isNotEmpty)
          'targetSellerId': targetSellerId.trim(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // Photos
  Future<void> uploadPhoto(Map<String, dynamic> photoData) async {
    try {
      await _dio.post('/sales/photos', data: photoData);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── Livros e Lotes (Book Batches) ───────────────────────────────────────

  Future<Map<String, dynamic>> createBookBatch(
    String eventName, {
    String? city,
    List<String>? clientIds,
    String? batchId,
    String? sessionId,
  }) async {
    try {
      final Map<String, dynamic> data = {'eventName': eventName};
      if (city != null && city.trim().isNotEmpty) {
        data['city'] = city.trim();
      }
      if (clientIds != null && clientIds.isNotEmpty) {
        data['clientIds'] = clientIds;
      }
      if (batchId != null && batchId.trim().isNotEmpty) {
        data['batchId'] = batchId.trim();
      }
      if (sessionId != null && sessionId.trim().isNotEmpty) {
        data['sessionId'] = sessionId.trim();
      }
      final res = await _dio.post('/books/close-event', data: data);
      return res.data is Map ? Map<String, dynamic>.from(res.data) : {};
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao fechar lote de evento');
    }
  }

  // Force send a single client to admin (Photographer)
  Future<void> forceSendClient(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-send');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao enviar ficha');
    }
  }

  // Force release a single client to stock (Admin)
  Future<void> forceReleaseClient(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-release');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao liberar ficha');
    }
  }

  // Resgate Admin (Vendedor -> Estoque)
  Future<void> forceReturnToStock(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-return-to-stock');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao resgatar ficha');
    }
  }

  // Resgate Vendedor (Vendedor -> AWAITING_RETURN)
  Future<void> forceReturn(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-return');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao forçar devolução');
    }
  }

  // Resgate Admin Rebolo (Rebolo -> Estoque Rebolo)
  Future<void> forceReturnReboloStock(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-return-rebolo-stock');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao resgatar ficha de rebolo');
    }
  }

  // Resgate Rebolo (Rebolo -> AWAITING_RETURN)
  Future<void> forceReturnRebolo(String clientId) async {
    try {
      await _dio.put('/books/client/$clientId/force-return-rebolo');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao forçar devolução de rebolo');
    }
  }

  Future<void> releaseBatchToStock(String batchId) async {
    try {
      await _dio.put('/books/batch/$batchId/release');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao liberar lote para o estoque');
    }
  }

  Future<void> updateBookBatchStatus(String id, String status) async {
    try {
      await _dio.put('/books/batch/$id', data: {'status': status});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar status do lote');
    }
  }

  Future<Map<String, dynamic>> getCoverStockInfo() async {
    try {
      final response = await _dio.get('/stock/info');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar informacoes de capas');
    }
  }

  Future<void> transferCovers(
    String sellerId,
    int quantity, {
    String operation = 'SEND',
    String? idempotencyKey,
  }) async {
    try {
      final Map<String, dynamic> data = {
        'sellerId': sellerId,
        'quantity': quantity.abs(),
        'operation': operation,
        'type': operation
      };
      if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty) {
        data['idempotencyKey'] = idempotencyKey.trim();
      }
      await _dio.post('/stock/transfer', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao transferir capas');
    }
  }

  Future<void> addAdminCoverStock(int quantity) async {
    try {
      await _dio.post('/stock/batch', data: {'quantity': quantity});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar estoque geral');
    }
  }

  Future<void> transferBetweenSellers(
    String recipientId,
    int quantity, {
    String? senderId,
  }) async {
    try {
      final Map<String, dynamic> data = {
        'recipientId': recipientId,
        'quantity': quantity,
      };
      if (senderId != null && senderId.trim().isNotEmpty) {
        data['senderId'] = senderId.trim();
      }
      await _dio.post('/stock/transfer-between-sellers', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao solicitar transferência');
    }
  }

  Future<void> returnDefectiveCovers(
    String sellerId,
    int quantity, {
    String origin = 'SELLER',
    String? idempotencyKey,
  }) async {
    try {
      final Map<String, dynamic> data = {
        'sellerId': sellerId,
        'quantity': quantity.abs(),
        'origin': origin,
      };
      if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty) {
        data['idempotencyKey'] = idempotencyKey.trim();
      }
      await _dio.post('/stock/defective', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao devolver capas defeituosas');
    }
  }

  Future<List<dynamic>> getPendingBookBatches() async {
    final all = await getBookBatches();
    return all.where((b) => b['status'] == 'AWAITING_RELEASE').toList();
  }

  Future<List<dynamic>> getBookBatches({bool includeConcluded = false}) async {
    try {
      final response = await _dio.get(
        '/books/batch',
        queryParameters: includeConcluded ? {'includeConcluded': 'true'} : null,
      );
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar lotes de books');
    }
  }

  Future<Map<String, dynamic>> updateBatchBaseCity(String batchId, String baseCity) async {
    try {
      final response = await _dio.patch('/books/batch/$batchId/base-city', data: {
        'baseCity': baseCity,
      });
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar localidade-base do lote');
    }
  }

  // ── Gestão de Frota (Fleet) ───────────────────────────────────────────

  Future<void> createCar(FormData data) async {
    try {
      await _dio.post('/fleet', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao cadastrar veículo');
    }
  }

  Future<void> updateCar(String id, dynamic data) async {
    try {
      await _dio.put('/fleet/$id', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar veículo');
    }
  }

  Future<void> deleteCar(String id) async {
    try {
      await _dio.delete('/fleet/$id');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao excluir veículo');
    }
  }

  Future<void> submitChecklist(dynamic data) async {
    try {
      await _dio.post('/fleet/checklist', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao enviar checklist');
    }
  }

  // Cache das últimas 4 buscas (com validação estrita de TTL e descarte de eventos vencidos em BRT -03:00)
  final List<Map<String, dynamic>> _searchCache = [];

  String _currentDateBrtIso() {
    final brt = DateTime.now().toUtc().subtract(const Duration(hours: 3));
    final y = brt.year.toString().padLeft(4, '0');
    final m = brt.month.toString().padLeft(2, '0');
    final d = brt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String? _normalizeEventDateIso(dynamic raw) {
    if (raw == null) return null;
    final head = raw.toString().trim().split('T').first.trim();
    if (head.isEmpty) return null;
    final isoMatch = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(head);
    if (isoMatch != null) return head;
    final brMatch = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(head);
    if (brMatch != null) {
      return '${brMatch.group(3)}-${brMatch.group(2)}-${brMatch.group(1)}';
    }
    return null;
  }

  Map<String, dynamic>? _sanitizeSearchCacheEntry(Map<String, dynamic> entry) {
    final savedAtStr = entry['savedAt']?.toString() ?? '';
    final savedAt = DateTime.tryParse(savedAtStr);
    if (savedAt == null) return null;

    final rawData = entry['data'];
    if (rawData is! Map) return null;
    final data = Map<String, dynamic>.from(rawData);

    final ttlDays = int.tryParse('${data['cacheTtlDays'] ?? 7}') ?? 7;
    if (ttlDays <= 0) return null;
    if (DateTime.now().difference(savedAt) >= Duration(days: ttlDays)) {
      return null;
    }

    final todayBrt = _currentDateBrtIso();
    final rawEvents = (data['events'] as List?) ?? const [];
    final validEvents = rawEvents.where((evt) {
      if (evt is! Map) return false;
      final startIso = _normalizeEventDateIso(evt['startDate']);
      final endIso = _normalizeEventDateIso(evt['endDate']) ?? startIso;
      if (endIso == null) return false;
      return endIso.compareTo(todayBrt) >= 0;
    }).toList();

    if (rawEvents.isNotEmpty && validEvents.isEmpty) {
      return null;
    }

    final sanitizedData = <String, dynamic>{
      ...data,
      'events': validEvents,
      'cached': true,
      'source': data['source'] ?? 'LOCAL_CACHE',
      'fetchedAt': data['fetchedAt'] ?? savedAtStr,
    };

    return {
      ...entry,
      'data': sanitizedData,
    };
  }

  List<Map<String, dynamic>> get cachedSearches {
    final cleaned = <Map<String, dynamic>>[];
    for (final entry in _searchCache) {
      final valid = _sanitizeSearchCacheEntry(entry);
      if (valid != null) {
        cleaned.add(valid);
      }
    }
    _searchCache
      ..clear()
      ..addAll(cleaned);
    return List<Map<String, dynamic>>.unmodifiable(_searchCache);
  }

  // AI Events
  Future<Map<String, dynamic>> searchEvents(String city,
      {bool forceRefresh = false}) async {
    final lowerCity = city.trim().toLowerCase();

    if (!forceRefresh) {
      final cachedIndex =
          _searchCache.indexWhere((c) => c['cityQuery'] == lowerCity);
      if (cachedIndex != -1) {
        final sanitized = _sanitizeSearchCacheEntry(_searchCache[cachedIndex]);
        if (sanitized != null) {
          _searchCache.removeAt(cachedIndex);
          _searchCache.insert(0, sanitized);
          return Map<String, dynamic>.from(sanitized['data'] as Map);
        } else {
          _searchCache.removeAt(cachedIndex);
        }
      }
    }

    try {
      final response = await _dio.post(
        '/events/search',
        queryParameters: forceRefresh ? {'force': 'true'} : null,
        data: {
          'city': city,
          if (forceRefresh) 'force': true,
        },
        options: Options(receiveTimeout: const Duration(seconds: 120)),
      );
      final dynamic rawBody = response.data;
      if (rawBody is! Map) {
        throw Exception('Resposta inválida do servidor ao buscar eventos.');
      }
      final Map<String, dynamic> responseData =
          Map<String, dynamic>.from(rawBody);

      _searchCache.removeWhere((c) => c['cityQuery'] == lowerCity);
      final ttlDays = int.tryParse('${responseData['cacheTtlDays'] ?? 7}') ?? 7;
      if (ttlDays > 0) {
        _searchCache.insert(0, {
          'cityQuery': lowerCity,
          'originalCity': city,
          'savedAt':
              responseData['fetchedAt']?.toString() ?? DateTime.now().toIso8601String(),
          'data': responseData,
        });

        if (_searchCache.length > 4) {
          _searchCache.removeLast();
        }
      }

      return responseData;
    } on DioException catch (e) {
      throw _buildEventSearchException(
        e,
        'Erro ao buscar eventos na IA (tempo limite excedido). Tente novamente.',
      );
    }
  }

  ApiException _buildEventSearchException(DioException e, String fallbackMessage) {
    final raw = e.response?.data;
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final errorMsg = (map['error'] ?? map['message'])?.toString();
      final errorCode = (map['errorCode'] ?? map['code'])?.toString();
      return ApiException(
        message: (errorMsg != null && errorMsg.trim().isNotEmpty)
            ? errorMsg.trim()
            : fallbackMessage,
        statusCode: e.response?.statusCode,
        errorCode: errorCode,
        details: map,
      );
    }
    return ApiException(
      message: fallbackMessage,
      statusCode: e.response?.statusCode,
    );
  }

  Future<Map<String, dynamic>> fetchStateRadar(String state,
      {bool force = false}) async {
    try {
      final response = await _dio.get(
        '/events/state-radar?state=$state&force=$force',
        options: Options(receiveTimeout: const Duration(seconds: 120)),
      );
      if (response.data is! Map) {
        throw Exception('Resposta inválida do servidor ao carregar o Radar Estadual.');
      }
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw _buildEventSearchException(
        e,
        'Erro ao buscar radar por estado. O servidor demorou para responder. Tente novamente.',
      );
    }
  }

  void clearEventSearchCache() {
    _searchCache.clear();
  }

  Future<Map<String, dynamic>> getEventSearchConfig() async {
    try {
      final resp = await _dio.get('/events/search-config');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveEventSearchConfig(
      Map<String, dynamic> payload) async {
    try {
      final resp = await _dio.put('/events/search-config', data: payload);
      _searchCache.clear();
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> resetEventSearchConfig() async {
    try {
      final resp = await _dio.post('/events/search-config/reset');
      _searchCache.clear();
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminEventSearchConfig(
      String companyId) async {
    try {
      final resp =
          await _dio.get('/superadmin/companies/$companyId/event-search-config');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveSuperAdminEventSearchConfig(
    String companyId,
    Map<String, dynamic> payload,
  ) async {
    try {
      final resp = await _dio.put(
        '/superadmin/companies/$companyId/event-search-config',
        data: payload,
      );
      _searchCache.clear();
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> resetSuperAdminEventSearchConfig(
      String companyId) async {
    try {
      final resp = await _dio
          .post('/superadmin/companies/$companyId/event-search-config/reset');
      _searchCache.clear();
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getCompanyOperationalConfig() async {
    try {
      final resp = await _dio.get('/company/operational-config');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveCompanyOperationalConfig(
      Map<String, dynamic> payload) async {
    try {
      final resp = await _dio.put('/company/operational-config', data: payload);
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> uploadCompanyOperationalLogo(
      String filePath) async {
    try {
      final formData = FormData.fromMap({
        'logo': await MultipartFile.fromFile(filePath),
      });
      final resp = await _dio.post(
        '/company/operational-config/logo',
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminOperationalConfig(
      String companyId) async {
    try {
      final resp =
          await _dio.get('/superadmin/companies/$companyId/operational-config');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveSuperAdminOperationalConfig(
    String companyId,
    Map<String, dynamic> payload,
  ) async {
    try {
      final resp = await _dio.put(
        '/superadmin/companies/$companyId/operational-config',
        data: payload,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> uploadSuperAdminOperationalLogo(
    String companyId,
    String filePath,
  ) async {
    try {
      final formData = FormData.fromMap({
        'logo': await MultipartFile.fromFile(filePath),
      });
      final resp = await _dio.post(
        '/superadmin/companies/$companyId/operational-config/logo',
        data: formData,
        options: Options(contentType: 'multipart/form-data'),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSellerCommissionOverrides({
    String? companyId,
  }) async {
    try {
      final path = (companyId != null && companyId.trim().isNotEmpty)
          ? '/superadmin/companies/$companyId/operational-config/seller-overrides'
          : '/company/operational-config/seller-overrides';
      final resp = await _dio.get(path);
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveSellerCommissionOverride({
    required String sellerId,
    double? customVirginCommissionPercent,
    double? customReboloCommissionPercent,
    double? customCreditInstallmentCommissionPercent,
    bool clear = false,
    String? companyId,
  }) async {
    try {
      final path = (companyId != null && companyId.trim().isNotEmpty)
          ? '/superadmin/companies/$companyId/operational-config/seller-overrides/$sellerId'
          : '/company/operational-config/seller-overrides/$sellerId';
      final resp = await _dio.put(path, data: {
        'customVirginCommissionPercent': customVirginCommissionPercent,
        'customReboloCommissionPercent': customReboloCommissionPercent,
        'customCreditInstallmentCommissionPercent':
            customCreditInstallmentCommissionPercent,
        'clear': clear,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getCompanyWhatsAppTemplates() async {
    try {
      final resp = await _dio.get('/company/whatsapp-templates');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  static String renderWhatsAppTemplate(
    String? template, {
    String? cliente,
    String? valor,
    String? vencimento,
    String? pix,
    String? empresa,
    String fallback = '',
  }) {
    final source = (template != null && template.trim().isNotEmpty)
        ? template.trim()
        : fallback;
    if (source.isEmpty) return '';

    String clean(String? v, String def) {
      final s = (v ?? '').trim();
      return s.isNotEmpty ? s : def;
    }

    final map = <String, String>{
      '{cliente}': clean(cliente, 'Cliente'),
      '{valor}': clean(valor, 'R\$ 0,00'),
      '{vencimento}': clean(vencimento, 'a combinar'),
      '{pix}': clean(pix, 'solicite com a equipe'),
      '{empresa}': clean(empresa, 'Lumora'),
    };

    return source.replaceAllMapped(
      RegExp(r'\{(cliente|valor|vencimento|pix|empresa)\}',
          caseSensitive: false),
      (m) => map[m.group(0)!.toLowerCase()] ?? m.group(0)!,
    );
  }

  // Roteiro Inteligente — clusters de prospectos dentro de 300km
  Future<Map<String, dynamic>> getSmartRoute() async {
    try {
      final response = await _dio.get('/events/smart-route');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      final errorMsg =
          (e.response?.data is Map) ? e.response?.data['error'] : null;
      throw Exception(errorMsg ?? 'Erro ao buscar roteiro inteligente.');
    }
  }

  Future<void> saveSellerClosing(
    Map<String, dynamic> closingData, {
    String? idempotencyKey,
  }) async {
    try {
      final existingKey = closingData['idempotencyKey']?.toString().trim();
      final effectiveKey = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : (existingKey != null && existingKey.isNotEmpty)
              ? existingKey
              : 'daily_closing_${DateTime.now().microsecondsSinceEpoch}_${closingData['sellerId'] ?? 'seller'}';
      final payload = <String, dynamic>{
        ...closingData,
        'idempotencyKey': effectiveKey,
      };
      await _dio.post(
        '/closing/daily',
        data: payload,
        options: Options(headers: {'X-Idempotency-Key': effectiveKey}),
      );
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao salvar fechamento');
    }
  }

  Future<Map<String, dynamic>> payRepasse(
    String sellerId,
    double amount, {
    required String direction,
    double? paidAmount,
    double? expectedAmount,
    bool? registerShortfallAsAdvance,
    String? advanceDeductionMode,
    int? advanceDeductionCents,
    String? closingReference,
    String? notes,
  }) async {
    try {
      final response = await _dio.post('/closing/pay-repasse', data: {
        'sellerId': sellerId,
        'amount': amount,
        'direction': direction,
        if (paidAmount != null) 'paidAmount': paidAmount,
        if (expectedAmount != null) 'expectedAmount': expectedAmount,
        if (registerShortfallAsAdvance != null)
          'registerShortfallAsAdvance': registerShortfallAsAdvance,
        if (advanceDeductionMode != null)
          'advanceDeductionMode': advanceDeductionMode,
        if (advanceDeductionCents != null)
          'advanceDeductionCents': advanceDeductionCents,
        if (closingReference != null && closingReference.isNotEmpty)
          'closingReference': closingReference,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      });
      return response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao pagar repasse');
    }
  }

  Future<Map<String, dynamic>> getAdvancesByRole(String role) async {
    try {
      final response = await _dio.get('/advances', queryParameters: {'role': role});
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getUserAdvanceStatement(String userId) async {
    try {
      final response = await _dio.get('/advances/user/$userId');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getMyAdvances() async {
    try {
      final response = await _dio.get('/advances/my');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> createAdvance({
    required String userId,
    required String profileRole,
    required String category,
    required int amountCents,
    String? dueDate,
    String? notes,
    String? receiptUrl,
    String? signatureBase64,
    String? batchId,
  }) async {
    try {
      final response = await _dio.post('/advances', data: {
        'userId': userId,
        'profileRole': profileRole,
        'category': category,
        'amountCents': amountCents,
        if (dueDate != null && dueDate.isNotEmpty) 'dueDate': dueDate,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        if (receiptUrl != null && receiptUrl.isNotEmpty) 'receiptUrl': receiptUrl,
        if (signatureBase64 != null && signatureBase64.isNotEmpty)
          'signatureBase64': signatureBase64,
        if (batchId != null && batchId.isNotEmpty) 'batchId': batchId,
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> settleAdvance({
    required String userId,
    required int amountCents,
    String? category,
    String? notes,
    String? receiptUrl,
    String? batchId,
  }) async {
    try {
      final response = await _dio.post('/advances/settle', data: {
        'userId': userId,
        'amountCents': amountCents,
        if (category != null && category.isNotEmpty) 'category': category,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
        if (receiptUrl != null && receiptUrl.isNotEmpty) 'receiptUrl': receiptUrl,
        if (batchId != null && batchId.isNotEmpty) 'batchId': batchId,
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateAdvanceConfig({
    int? advanceAlertLimitCents,
    int? advanceAlertDays,
  }) async {
    try {
      final response = await _dio.patch('/advances/config', data: {
        if (advanceAlertLimitCents != null)
          'advanceAlertLimitCents': advanceAlertLimitCents,
        if (advanceAlertDays != null) 'advanceAlertDays': advanceAlertDays,
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<String> getMyPixKey() async {
    try {
      final response = await _dio.get('/users/me/pix-key');
      return response.data['pixKey']?.toString() ?? '';
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<String> saveMyPixKey(String pixKey) async {
    try {
      final response =
          await _dio.put('/users/me/pix-key', data: {'pixKey': pixKey.trim()});
      return response.data['pixKey']?.toString() ?? '';
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 24: Cancelamento, Estorno ou Desconto com Devolução de Venda (Exclusivo Admin)
  Future<Map<String, dynamic>> refundOrCancelSale({
    required String saleId,
    required String type,
    double? amount,
    int? amountCents,
    required String reason,
    String? receiptUrl,
  }) async {
    try {
      final response = await _dio.post(
        '/sales/$saleId/refund-or-cancel',
        data: {
          'type': type,
          if (amount != null) 'amount': amount,
          if (amountCents != null) 'amountCents': amountCents,
          'reason': reason.trim(),
          if (receiptUrl != null && receiptUrl.trim().isNotEmpty)
            'receiptUrl': receiptUrl.trim(),
        },
      );
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 24: Lista o histórico de cancelamentos/estornos/descontos de uma venda
  Future<Map<String, dynamic>> getSaleAdjustments(String saleId) async {
    try {
      final response = await _dio.get('/sales/$saleId/adjustments');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getCompanyPixKey() async {
    try {
      final response = await _dio.get('/closing/company-pix');
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveCompanyPixKey(
    String companyPixKey, {
    String? pixKeyType,
    String? reason,
  }) async {
    try {
      final response = await _dio.patch('/closing/company-pix', data: {
        'companyPixKey': companyPixKey.trim(),
        if (pixKeyType != null && pixKeyType.trim().isNotEmpty)
          'companyPixKeyType': pixKeyType.trim().toUpperCase(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> deleteMyAccount(
    String currentPassword, {
    String? reason,
  }) async {
    try {
      final response = await _dio.post('/users/me/delete-account', data: {
        'currentPassword': currentPassword,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      final result = Map<String, dynamic>.from(response.data as Map);
      clearToken();
      return result;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<void> saveProspect(Map<String, dynamic> eventData) async {
    try {
      await _dio.post('/events', data: eventData);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao salvar prospect');
    }
  }

  Future<List<dynamic>> getProspects() async {
    try {
      final response = await _dio.get('/events');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar prospects');
    }
  }

  Future<List<dynamic>> getUpcomingEvents() async {
    try {
      final response = await _dio.get('/events/upcoming');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar eventos próximos');
    }
  }

  Future<void> toggleFavorite(String eventId, bool isFavorite) async {
    try {
      await _dio
          .put('/events/$eventId/favorite', data: {'isFavorite': isFavorite});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao favoritar evento');
    }
  }

  Future<void> transformToProspect(String eventId) async {
    try {
      await _dio.put('/events/$eventId/prospect', data: {'isProspect': true});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao transformar em prospect');
    }
  }

  Future<void> updateProspect(String eventId, Map<String, dynamic> data) async {
    try {
      await _dio.put('/events/$eventId', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar prospect');
    }
  }

  Future<void> deleteProspect(String eventId) async {
    try {
      await _dio.delete('/events/$eventId');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao excluir prospect');
    }
  }

  Future<void> savePlannedCost(Map<String, dynamic> costData) async {
    try {
      // Re-use costs endpoint but passing status='PLANNED' and eventId
      costData['status'] = 'PLANNED';
      await _dio.post('/costs', data: costData);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao salvar custo planejado');
    }
  }

  // ── Finanças e Custos ───────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getFinanceOverview() async {
    try {
      final response = await _dio.get('/finance/overview');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fluxo de caixa');
    }
  }

  Future<Map<String, dynamic>> getClosingData(String city,
      {List<String>? sellerIds, String? date}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (sellerIds != null && sellerIds.isNotEmpty) {
        queryParams['sellerIds'] = sellerIds.join(',');
      }
      if (date != null && date.isNotEmpty) {
        queryParams['date'] = date;
      }

      final response = await _dio.get(
        '/closing/city/$city',
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fechamento');
    }
  }

  Future<Map<String, dynamic>> getCustomMetrics(
      {List<String>? sellerIds,
      String? startDate,
      String? endDate,
      String? city}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (sellerIds != null && sellerIds.isNotEmpty) {
        queryParams['sellerIds'] = sellerIds.join(',');
      }
      if (startDate != null && startDate.isNotEmpty) {
        queryParams['startDate'] = startDate;
      }
      if (endDate != null && endDate.isNotEmpty) {
        queryParams['endDate'] = endDate;
      }
      if (city != null && city.isNotEmpty) {
        queryParams['city'] = city;
      }

      final response = await _dio.get(
        '/closing/custom',
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      final data = e.response?.data;
      final errorMsg = (data is Map) ? data['error'] : data?.toString();
      throw Exception(errorMsg ?? 'Erro ao buscar métricas customizadas');
    }
  }

  Future<Map<String, dynamic>> getSellerClosing(String sellerId) async {
    try {
      final response = await _dio.get('/closing/daily/$sellerId');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fechamento');
    }
  }

  Future<Map<String, dynamic>> getPhotographerClosing(
      String photographerId) async {
    try {
      final response = await _dio.get('/closing/photographer/$photographerId');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fechamento');
    }
  }

  Future<List<dynamic>> getPendingCosts() async {
    try {
      final response = await _dio.get('/finance/pending-costs');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar custos pendentes');
    }
  }

  Future<void> updateCostStatus(String costId, String status) async {
    try {
      await _dio.put('/finance/costs/$costId/status', data: {'status': status});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar status do custo');
    }
  }

  Future<Map<String, dynamic>> getHealthDashboard() async {
    try {
      final response = await _dio.get('/finance/health');
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar indicadores de saúde');
    }
  }

  Future<void> submitCost(Map<String, dynamic> costData,
      {String? idempotencyKey}) async {
    try {
      final payload = idempotencyKey != null && idempotencyKey.isNotEmpty
          ? {...costData, 'idempotencyKey': idempotencyKey}
          : costData;
      await _dio.post(
        '/costs',
        data: payload,
        options: idempotencyKey != null && idempotencyKey.isNotEmpty
            ? Options(headers: {'X-Idempotency-Key': idempotencyKey})
            : null,
      );
    } on DioException catch (e) {
      throw ApiRequestException(_extractError(e), retryable: _isRetryable(e));
    }
  }

  Future<Map<String, dynamic>> getAppVersion() async {
    try {
      final response = await _dio.get('/app/version');
      return response.data as Map<String, dynamic>;
    } on DioException {
      return {'version': '1.0.0', 'mandatory': false, 'downloadUrl': ''};
    } catch (_) {
      return {'version': '1.0.0', 'mandatory': false, 'downloadUrl': ''};
    }
  }

  // ── Funcionários (Users) ──────────────────────────────────────────────────

  Future<List<dynamic>> getUsers() async {
    try {
      final response = await _dio.get('/users');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar funcionários');
    }
  }

  Future<void> createUser(FormData data) async {
    try {
      await _dio.post('/users', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao criar funcionário');
    }
  }

  Future<void> updateUser(String id, FormData data) async {
    try {
      await _dio.put('/users/$id', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar funcionário');
    }
  }

  Future<void> deleteUser(String id) async {
    try {
      await _dio.delete('/users/$id');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao excluir funcionário');
    }
  }

  // ── Equipes (Teams) ───────────────────────────────────────────────────────

  Future<List<dynamic>> getTeams() async {
    try {
      final response = await _dio.get('/teams');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar equipes');
    }
  }

  Future<Map<String, dynamic>> createTeam(Map<String, dynamic> data) async {
    try {
      final res = await _dio.post('/teams', data: data);
      return res.data;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao criar equipe');
    }
  }

  Future<void> updateTeam(String id, Map<String, dynamic> data) async {
    try {
      await _dio.put('/teams/$id', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao atualizar equipe');
    }
  }

  Future<void> deleteTeam(String id) async {
    try {
      await _dio.delete('/teams/$id');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao excluir equipe');
    }
  }

  // ── Frota (Cars) ──────────────────────────────────────────────────────────

  Future<List<dynamic>> getCars() async {
    try {
      final response = await _dio.get('/fleet');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar frota');
    }
  }

  Future<String> uploadFile(String filePath) async {
    try {
      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath),
      });
      final response = await _dio.post('/upload', data: formData);
      return response.data['url'];
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── Notificações (Notifications) ──────────────────────────────────────────

  Future<List<dynamic>> getNotifications() async {
    try {
      final response = await _dio.get('/notifications');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar notificações');
    }
  }

  Future<void> actionNotification(String id, String actionType,
      {Map<String, dynamic>? extraData}) async {
    try {
      final data = <String, dynamic>{'actionType': actionType};
      if (extraData != null) {
        data.addAll(extraData);
      }
      await _dio.post('/notifications/$id/action', data: data);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao processar notificação');
    }
  }

  Future<void> markNotificationRead(String id) async {
    try {
      await _dio.patch('/notifications/$id/read');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao marcar notificação como lida');
    }
  }

  Future<void> updateFcmToken(String token) async {
    try {
      await _dio.put('/users/me/fcm-token', data: {'token': token});
    } catch (e) {
      if (kDebugMode) {
        final code = e is DioException ? e.response?.statusCode : null;
        debugPrint('Failed to sync FCM token (status: $code)');
      }
    }
  }

  Future<void> createNotification({
    required String title,
    required String message,
    required String type,
    String? priority,
    String? targetRole,
    String? targetUserId,
  }) async {
    try {
      await _dio.post('/notifications', data: {
        'title': title,
        'message': message,
        'type': type,
        'priority': priority ?? 'NORMAL',
        'targetRole': targetRole,
        'targetUserId': targetUserId,
      });
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao criar notificação');
    }
  }

  Future<void> releaseCity(String city) async {
    try {
      await _dio.put('/clients/release-city', data: {'city': city});
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao liberar lotes da cidade');
    }
  }

  Future<void> createEditRequest({
    required String clientId,
    required Map<String, dynamic> proposedData,
    String? reason,
  }) async {
    try {
      final userResponse = await _dio.get('/users/me');
      final photographerId = userResponse.data['id'];

      await _dio.post('/edit-requests', data: {
        'clientId': clientId,
        'photographerId': photographerId,
        'proposedData': proposedData,
        'reason': reason,
      });
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao criar solicitação de edição');
    }
  }

  Future<List<dynamic>> getProductionSummary() async {
    try {
      final response = await _dio.get('/clients/production-summary');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar resumo de produção');
    }
  }

  Future<List<dynamic>> getClientsByPhotographer() async {
    try {
      final response = await _dio.get('/clients/photographer');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fichas');
    }
  }

  Future<List<dynamic>> getClientsBySeller() async {
    try {
      final response = await _dio.get('/clients/seller');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar fichas do vendedor');
    }
  }

  Future<List<dynamic>> getPersonalAppointments(String sellerId,
      {DateTime? from}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (from != null) {
        queryParams['from'] = from.toUtc().toIso8601String();
      }
      final response = await _dio.get(
        '/appointments/seller/$sellerId',
        queryParameters: queryParams.isEmpty ? null : queryParams,
      );
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<dynamic>> getUnifiedAppointments(String sellerId,
      {DateTime? from}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (from != null) {
        queryParams['from'] = from.toUtc().toIso8601String();
      }
      final response = await _dio.get(
        '/appointments/unified/$sellerId',
        queryParameters: queryParams.isEmpty ? null : queryParams,
      );
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> createPersonalAppointment({
    required String sellerId,
    required String title,
    String? description,
    required DateTime dateTime,
  }) async {
    try {
      final brIso =
          '${dateTime.year.toString().padLeft(4, '0')}-${dateTime.month.toString().padLeft(2, '0')}-${dateTime.day.toString().padLeft(2, '0')}T${dateTime.hour.toString().padLeft(2, '0')}:${dateTime.minute.toString().padLeft(2, '0')}:00-03:00';
      final response = await _dio.post('/appointments', data: {
        'sellerId': sellerId,
        'title': title,
        'description': description,
        'dateTime': brIso,
      });
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateAppointment(
    String appointmentId, {
    String? title,
    String? description,
    String? observation,
    String? date,
    String? time,
    String? dateTime,
  }) async {
    try {
      final response = await _dio.put('/appointments/$appointmentId', data: {
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (observation != null) 'observation': observation,
        if (date != null) 'date': date,
        if (time != null) 'time': time,
        if (dateTime != null) 'dateTime': dateTime,
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<void> deleteAppointment(String appointmentId) async {
    try {
      await _dio.delete('/appointments/$appointmentId');
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getCityClosingPreview(String city) async {
    try {
      final response = await _dio.get(
        '/closing/city/preview',
        queryParameters: {'city': city},
      );
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar prévia de fechamento');
    }
  }

  Future<Map<String, dynamic>> closeCity(String city, {String? event}) async {
    try {
      final response = await _dio.post('/closing/city', data: {
        'city': city,
        if (event != null && event.trim().isNotEmpty) 'event': event.trim(),
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao realizar fechamento de cidade');
    }
  }

  Future<List<Map<String, dynamic>>> getCitiesClosingPreview() async {
    try {
      final response = await _dio.get('/closing/cities/preview');
      final list = response.data as List<dynamic>;
      return list.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar prévia de fechamento de cidades');
    }
  }

  Future<Map<String, dynamic>> closeMultipleCities(List<String> cities, {String? event}) async {
    try {
      final response = await _dio.post('/closing/cities', data: {
        'cities': cities,
        if (event != null && event.trim().isNotEmpty) 'event': event.trim(),
      });
      return Map<String, dynamic>.from(response.data as Map);
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao realizar fechamento de cidades');
    }
  }

  Future<List<dynamic>> getPendingEditRequests() async {
    try {
      final response = await _dio.get('/edit-requests/pending');
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar solicitações');
    }
  }

  Future<void> approveEditRequest(String id) async {
    try {
      await _dio.post('/edit-requests/$id/approve');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao aprovar solicitação');
    }
  }

  Future<void> rejectEditRequest(String id) async {
    try {
      await _dio.post('/edit-requests/$id/reject');
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao rejeitar solicitação');
    }
  }

  Future<List<dynamic>> searchBooks(String query) async {
    try {
      final response =
          await _dio.get('/books/search', queryParameters: {'q': query});
      return response.data as List<dynamic>;
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao buscar livros');
    }
  }

  Future<Map<String, dynamic>> getPendingReturns() async {
    try {
      final res = await _dio.get('/books/pending-returns');
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'totalPending': 0, 'totalScanned': 0, 'totalExpected': 0, 'groups': []};
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao consultar pendências de devolução física');
    }
  }

  Future<Map<String, dynamic>> receiveReturnedBook(
    String identifier, {
    String? condition,
  }) async {
    try {
      final res = await _dio.post('/books/receive-return', data: {
        'identifier': identifier,
        'sequenceNumber': identifier,
        'qrCode': identifier,
        if (condition != null && condition.isNotEmpty) 'condition': condition,
      });
      if (res.data is Map) {
        return Map<String, dynamic>.from(res.data as Map);
      }
      return {'success': true};
    } on DioException catch (e) {
      throw Exception(
          (e.response?.data is Map ? e.response?.data['error'] : null) ??
              'Erro ao receber devolução');
    }
  }

  Future<String> downloadBackup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');

      final res = await _dio.get('/backup/download',
          options: Options(
            headers: {'Authorization': 'Bearer $token'},
            responseType: ResponseType.plain, // To get the raw JSON string
          ));

      if (res.statusCode == 200) {
        return res.data.toString();
      } else {
        throw Exception('Failed to download backup');
      }
    } catch (e) {
      if (kDebugMode) {
        final code = e is DioException ? e.response?.statusCode : null;
        debugPrint('Error downloading backup (status: $code)');
      }
      throw Exception('Network error');
    }
  }

  Future<void> restoreBackup(String filePath, {bool force = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');

      final formData = FormData.fromMap({
        'file': await MultipartFile.fromFile(filePath, filename: 'backup.json'),
      });

      final res = await _dio.post(
        '/backup/restore',
        queryParameters: {'force': force},
        data: formData,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      if (res.statusCode != 200) {
        throw Exception('Failed to restore backup');
      }
    } on DioException catch (e) {
      if (e.response?.statusCode == 409) {
        // Specifically throw to handle conflict
        throw Exception(
            'CONFLICT: ${(e.response?.data is Map ? e.response?.data['error'] : null)}');
      }
      throw Exception('Network error');
    } catch (e) {
      if (kDebugMode) {
        final code = e is DioException ? e.response?.statusCode : null;
        debugPrint('Error restoring backup (status: $code)');
      }
      throw Exception('Error restoring backup');
    }
  }

  Future<String> getDailyQuote() async {
    try {
      final res = await _dio.get('/quotes/random');
      if (res.statusCode == 200 && res.data != null) {
        final quoteData = res.data;
        if (quoteData['texto'] != null && quoteData['autor'] != null) {
          return '"${quoteData['texto']}" - ${quoteData['autor']}';
        }
      }
      return '';
    } catch (e) {
      if (kDebugMode) {
        final code = e is DioException ? e.response?.statusCode : null;
        debugPrint('Error fetching daily quote (status: $code)');
      }
      return '';
    }
  }

  // ── Estatísticas / BI ──────────────────────────────────────
  Future<dynamic> getStatsBooks(
      {String? from,
      String? to,
      String? city,
      String? event,
      String? batchId}) async {
    final queryParams = <String, String>{};
    if (from != null) queryParams['from'] = from;
    if (to != null) queryParams['to'] = to;
    if (city != null) queryParams['city'] = city;
    if (event != null) queryParams['event'] = event;
    if (batchId != null) queryParams['batchId'] = batchId;
    final resp = await _dio.get('/stats/books',
        queryParameters: queryParams.isEmpty ? null : queryParams);
    return resp.data;
  }

  Future<dynamic> getStatsAiInsights(Map<String, dynamic> statsData) async {
    final resp = await _dio.post(
      '/stats/books/ai-insights',
      data: statsData,
      options: Options(receiveTimeout: const Duration(seconds: 120)),
    );
    return resp.data;
  }

  Future<dynamic> getStatsRebolos() async {
    final resp = await _dio.get('/stats/rebolos');
    return resp.data;
  }

  Future<void> updateProfileName(String newName) async {
    await _dio.put('/users/profile', data: {'name': newName});
  }

  Future<void> approveEventRoi(String eventId,
      {required double totalCost, double? expectedRevenue}) async {
    await _dio.patch('/events/$eventId/approve-roi', data: {
      'totalCost': totalCost,
      if (expectedRevenue != null) 'expectedRevenue': expectedRevenue,
    });
  }

  Future<void> batchAssignClients(
      List<String> clientIds, String sellerId) async {
    await _dio.patch('/clients/batch-assign', data: {
      'clientIds': clientIds,
      'assignedSellerId': sellerId,
    });
  }

  Future<List<dynamic>> getSellers() async {
    try {
      final resp = await _dio.get('/users');
      final List<dynamic> users = resp.data;
      return users.where((u) {
        final role = (u['role'] ?? '').toString().toUpperCase();
        return role == 'VENDEDOR' ||
            role == 'SELLER' ||
            role == 'ADMIN' ||
            role == 'SUPER_ADMIN';
      }).toList();
    } catch (_) {
      return [];
    }
  }

  // ================= Crediário Interno / Parcelado =================
  Future<Map<String, dynamic>> getCreditOverview({
    String? sellerId,
    String? startDate,
    String? endDate,
  }) async {
    try {
      final params = <String, dynamic>{
        if (sellerId != null && sellerId.isNotEmpty) 'sellerId': sellerId,
        if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
      };
      final resp = await _dio.get('/credit/overview', queryParameters: params);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<dynamic>> getCreditAgreements({
    String? search,
    String? status,
    String? sellerId,
    String? startDate,
    String? endDate,
    String? dateFilterType,
    int? limit,
    int? skip,
  }) async {
    try {
      final params = <String, dynamic>{
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (status != null && status.isNotEmpty) 'status': status,
        if (sellerId != null && sellerId.isNotEmpty) 'sellerId': sellerId,
        if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
        if (dateFilterType != null && dateFilterType.isNotEmpty) 'dateFilterType': dateFilterType,
        if (limit != null && limit > 0) 'limit': limit,
        if (skip != null && skip >= 0) 'skip': skip,
      };
      final resp = await _dio.get('/credit/agreements', queryParameters: params);
      final list = List<dynamic>.from(resp.data);
      if (list.isNotEmpty && list.first is Map) {
        final cName = (list.first as Map)['companyName']?.toString();
        setCompanyDisplayName(cName);
      }
      return list;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getCreditAgreementDetails(String id) async {
    try {
      final resp = await _dio.get('/credit/agreements/$id');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> registerCreditPayment(
      String agreementId, Map<String, dynamic> data) async {
    try {
      final payload = Map<String, dynamic>.from(data);
      final rawKey = payload['idempotencyKey']?.toString().trim() ?? '';
      if (rawKey.isEmpty) {
        payload['idempotencyKey'] =
            'api_${agreementId}_${DateTime.now().microsecondsSinceEpoch}';
      }
      final resp = await _dio.post('/credit/agreements/$agreementId/payments',
          data: payload);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> registerCreditPaymentBatch(
    String agreementId, {
    required List<String> installmentIds,
    String paymentMethod = 'CASH',
    String destination = 'COMPANY_ACCOUNT',
    String? paidAt,
    String? notes,
    String? idempotencyKey,
  }) async {
    try {
      final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : 'mob_batch_${agreementId}_${DateTime.now().microsecondsSinceEpoch}';
      final resp = await _dio.post(
        '/credit/agreements/$agreementId/payments/batch',
        data: {
          'installmentIds': installmentIds,
          'paymentMethod': paymentMethod,
          'destination': destination,
          if (paidAt != null && paidAt.trim().isNotEmpty) 'paidAt': paidAt.trim(),
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
          'idempotencyKey': key,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateCreditInstallment(
    String agreementId,
    String installmentId, {
    String? dueDate,
    double? amount,
    int? amountCents,
    String? notes,
  }) async {
    try {
      final resp = await _dio.put(
        '/credit/agreements/$agreementId/installments/$installmentId',
        data: {
          if (dueDate != null && dueDate.trim().isNotEmpty)
            'dueDate': dueDate.trim(),
          if (amount != null) 'amount': amount,
          if (amountCents != null) 'amountCents': amountCents,
          if (notes != null) 'notes': notes.trim(),
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> reverseCreditPayment(String paymentId,
      {required String reason}) async {
    try {
      final resp = await _dio
          .post('/credit/payments/$paymentId/reverse', data: {'reason': reason});
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> renegotiateCreditAgreement(
      String agreementId, Map<String, dynamic> data) async {
    try {
      final payload = Map<String, dynamic>.from(data);
      final rawKey = payload['idempotencyKey']?.toString().trim() ?? '';
      if (rawKey.isEmpty) {
        payload['idempotencyKey'] =
            'reneg_${agreementId}_${DateTime.now().microsecondsSinceEpoch}';
      }
      final resp = await _dio
          .post('/credit/agreements/$agreementId/renegotiate', data: payload);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> unblockSeller(String userId,
      {required String reason}) async {
    try {
      final resp = await _dio.post('/users/$userId/unblock', data: {
        'reason': reason,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> payCreditCommission(String commissionId) async {
    try {
      final resp = await _dio.post('/credit/commissions/$commissionId/pay');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> payCreditCommissionsBatch({
    required String sellerId,
    required List<String> commissionIds,
    String paymentMethod = 'PIX',
    String? notes,
    String? receiptUrl,
    String? idempotencyKey,
  }) async {
    try {
      final resp = await _dio.post('/credit/commissions/pay', data: {
        'sellerId': sellerId,
        'commissionIds': commissionIds,
        'paymentMethod': paymentMethod,
        'notes': notes,
        'receiptUrl': receiptUrl,
        'idempotencyKey': idempotencyKey,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<dynamic>> getSellersCreditSummary({
    String? startDate,
    String? endDate,
    String? competence,
    String? context,
  }) async {
    try {
      final qParams = <String, dynamic>{};
      if (startDate != null && startDate.isNotEmpty) qParams['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) qParams['endDate'] = endDate;
      if (competence != null && competence.isNotEmpty) qParams['competence'] = competence;
      if (context != null && context.isNotEmpty) qParams['context'] = context;

      final resp = await _dio.get('/credit/sellers-summary', queryParameters: qParams.isNotEmpty ? qParams : null);
      return List<dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getMyCompanyIntegrations() async {
    try {
      final resp = await _dio.get('/company/integrations');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveCompanyIntegration(Map<String, dynamic> data) async {
    try {
      final resp = await _dio.post('/company/integrations', data: data);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> deleteCompanyIntegration(
    String id, {
    required String passwordConfirmation,
  }) async {
    try {
      final resp = await _dio.delete(
        '/company/integrations/' + id,
        data: {
          'passwordConfirmation': passwordConfirmation,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> testCompanyIntegration(String id) async {
    try {
      final resp = await _dio.post('/company/integrations/' + id + '/test');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateCompanyIntegrationLimits(
    String id, {
    int? monthlyBudgetLimitCents,
    int? monthlyUnitsLimit,
    required String passwordConfirmation,
  }) async {
    try {
      final resp = await _dio.patch(
        '/company/integrations/' + id + '/limits',
        data: {
          'monthlyBudgetLimitCents': monthlyBudgetLimitCents,
          'monthlyUnitsLimit': monthlyUnitsLimit,
          'passwordConfirmation': passwordConfirmation,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> lookupCep(String cep) async {
    final clean = cep.replaceAll(RegExp(r'\D'), '');
    try {
      final resp = await _dio.get(
        '/integrations/cep/' + clean,
        options: Options(
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSellerCreditPortfolio({String? sellerId, String? competence}) async {
    try {
      final params = <String>[];
      if (sellerId != null && sellerId.isNotEmpty) params.add('sellerId=$sellerId');
      if (competence != null && competence.isNotEmpty) params.add('competence=$competence');
      final query = params.isNotEmpty ? '?${params.join('&')}' : '';
      final resp = await _dio.get('/credit/seller/portfolio$query');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }


  Future<Map<String, dynamic>> getAsaasConfig() async {
    try {
      final resp = await _dio.get('/credit/asaas/config');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateAsaasConfig(Map<String, dynamic> data) async {
    try {
      final resp = await _dio.post('/credit/asaas/config', data: data);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> emitAsaasCharges(String agreementId) async {
    try {
      final resp = await _dio.post('/credit/agreements/$agreementId/emit-asaas');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<dynamic>> getAsaasDuplicateAlerts({String? status}) async {
    try {
      final query = status != null ? {'status': status} : null;
      final resp = await _dio.get('/credit/asaas/duplicate-alerts', queryParameters: query);
      return List<dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> resolveAsaasDuplicateAlert(
      String id, String action, {String? notes}) async {
    try {
      final resp = await _dio
          .post('/credit/asaas/duplicate-alerts/$id/resolve', data: {
        'action': action,
        'notes': notes,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ================= Fechamento Mensal do Crediário (Etapa 2) =================

  /// Retorna a configuração de datas do fechamento do crediário (Data de Início, Data de Término e Data de Pagamento)
  Future<Map<String, dynamic>> getCreditClosingConfig() async {
    try {
      final resp = await _dio.get('/credit/closing-config');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Atualiza a configuração de datas do fechamento do crediário e data de pagamento ao vendedor (Admin)
  Future<Map<String, dynamic>> updateCreditClosingConfig({
    required String startDate,
    required String endDate,
    required String payoutDate,
  }) async {
    try {
      final resp = await _dio.put('/credit/closing-config', data: {
        'startDate': startDate,
        'endDate': endDate,
        'payoutDate': payoutDate,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Retorna os 4 estados visíveis de comissão para a carteira do vendedor
  Future<Map<String, dynamic>> getSellerFourStates({String? sellerId}) async {
    try {
      final query = sellerId != null ? {'sellerId': sellerId} : null;
      final resp = await _dio.get('/credit/seller/four-states', queryParameters: query);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Lista fechamentos mensais de crediário
  Future<List<dynamic>> getMonthlyCreditClosings({
    String? competence,
    String? sellerId,
    String? status,
  }) async {
    try {
      final params = <String, dynamic>{
        if (competence != null) 'competence': competence,
        if (sellerId != null) 'sellerId': sellerId,
        if (status != null) 'status': status,
      };
      final resp = await _dio.get('/credit/monthly-closings', queryParameters: params);
      return List<dynamic>.from(resp.data['closings'] ?? []);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Detalhes de um fechamento mensal
  Future<Map<String, dynamic>> getMonthlyCreditClosingDetail(String id) async {
    try {
      final resp = await _dio.get('/credit/monthly-closings/$id');
      return Map<String, dynamic>.from(resp.data['closing'] ?? resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Processa fechamento formal de uma competência encerrada para um vendedor
  Future<Map<String, dynamic>> processMonthlyCreditClosing({
    required String sellerId,
    required String competence,
    String? notes,
    String? startDate,
    String? endDate,
    String? payoutDate,
  }) async {
    try {
      final resp = await _dio.post('/credit/monthly-closings/process', data: {
        'sellerId': sellerId,
        'competence': competence,
        if (notes != null) 'notes': notes,
        if (startDate != null) 'startDate': startDate,
        if (endDate != null) 'endDate': endDate,
        if (payoutDate != null) 'payoutDate': payoutDate,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Registra acerto (parcial ou integral) do fechamento mensal
  Future<Map<String, dynamic>> recordMonthlyCreditPayout({
    required String closingId,
    required int amountCents,
    String paymentMethod = 'PIX',
    String? receiptUrl,
    String? notes,
    String? idempotencyKey,
  }) async {
    try {
      final resp = await _dio.post('/credit/monthly-closings/$closingId/payout', data: {
        'amountCents': amountCents,
        'paymentMethod': paymentMethod,
        if (receiptUrl != null) 'receiptUrl': receiptUrl,
        if (notes != null) 'notes': notes,
        if (idempotencyKey != null) 'idempotencyKey': idempotencyKey,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── Etapa 5 · Serasa (Sandbox Estrito, STJ Súmulas 359 & 548) ───────────────

  Future<Map<String, dynamic>> getSerasaAgreements({
    String? status,
    String? search,
  }) async {
    try {
      final params = <String, dynamic>{};
      if (status != null && status.isNotEmpty && status != 'ALL') {
        params['status'] = status;
      }
      if (search != null && search.trim().isNotEmpty) {
        params['search'] = search.trim();
      }
      final resp = await _dio.get('/credit/serasa/agreements', queryParameters: params);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getAgreementSerasaStatus(String agreementId) async {
    try {
      final resp = await _dio.get('/credit/agreements/$agreementId/serasa');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> requestAgreementSerasaNegativation(
    String agreementId, {
    required String reason,
    String? notes,
    String? idempotencyKey,
  }) async {
    try {
      final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : 'serasa_req_${agreementId}_${DateTime.now().microsecondsSinceEpoch}';
      final resp = await _dio.post('/credit/agreements/$agreementId/serasa/request', data: {
        'environment': 'SANDBOX',
        'reason': reason,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        'idempotencyKey': key,
      });
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> transitionSerasaRecord(
    String agreementId,
    String recordId, {
    required String targetStatus,
    required String reason,
    String? idempotencyKey,
  }) async {
    try {
      final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : 'serasa_tr_${recordId}_${targetStatus}_${DateTime.now().microsecondsSinceEpoch}';
      final resp = await _dio.post(
        '/credit/agreements/$agreementId/serasa/$recordId/transition',
        data: {
          'targetStatus': targetStatus,
          'reason': reason,
          'idempotencyKey': key,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> retrySerasaRemoval(
    String agreementId,
    String recordId, {
    String? reason,
    String? idempotencyKey,
  }) async {
    try {
      final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
          ? idempotencyKey.trim()
          : 'serasa_retry_${recordId}_${DateTime.now().microsecondsSinceEpoch}';
      final resp = await _dio.post(
        '/credit/agreements/$agreementId/serasa/$recordId/retry-removal',
        data: {
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
          'idempotencyKey': key,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── Central do Proprietário (Bloco 1) ──────────────────────────────────────

  /// Reautenticação reforçada (Step-Up Auth) com senha
  Future<Map<String, dynamic>> ownerStepUpAuth(String password, {String? reason}) async {
    try {
      final resp = await _dio.post('/owner/auth/step-up', data: {
        'password': password,
        if (reason != null) 'reason': reason,
      });
      final map = Map<String, dynamic>.from(resp.data);
      final token = (map['stepUpToken'] ?? map['token'])?.toString();
      final expStr = map['expiresAt']?.toString();
      final exp = expStr != null ? DateTime.tryParse(expStr) : null;
      setStepUpSession(token, expiresAt: exp);
      return map;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Revoga a sessão de step-up auth atual
  Future<void> ownerRevokeStepUp({String? stepUpToken}) async {
    final effective = stepUpToken ?? _stepUpToken;
    clearStepUpSession();
    try {
      final headers = <String, dynamic>{};
      if (effective != null && effective.isNotEmpty) {
        headers['X-Step-Up-Token'] = effective;
      }
      await _dio.post('/owner/auth/step-up/revoke', options: Options(headers: headers));
    } catch (_) {}
  }

  /// Perfil e capacidades do proprietário
  Future<Map<String, dynamic>> getOwnerProfile() async {
    try {
      final resp = await _dio.get('/owner/profile');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 59/60: Carrega catálogo canônico de módulos e presets para o SuperAdmin
  Future<Map<String, dynamic>> getOwnerFeatureCatalog() async {
    try {
      final resp = await _dio.get('/owner/feature-catalog');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 59/60: Carrega as funcionalidades ativas da empresa autenticada
  Future<Map<String, dynamic>> getCompanyFeatures() async {
    try {
      final resp = await _dio.get('/company/features');
      final dataMap = Map<String, dynamic>.from(resp.data as Map);
      if (!_isIsolatedSession) {
        onCompanyFeaturesUpdated?.call(dataMap);
      }
      return dataMap;
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 59/60: Cadastra ficha direta pronta para venda (Modo Solo / Admin sem lote)
  Future<Map<String, dynamic>> createDirectClient(Map<String, dynamic> data) async {
    try {
      final resp = await _dio.post('/clients/direct', data: data);
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Listar empresas na Central do Proprietário
  Future<List<Map<String, dynamic>>> getOwnerCompanies({
    String? status,
    String? search,
    String? classification = 'OPERATIONAL',
  }) async {
    try {
      final queryParams = <String, dynamic>{};
      if (status != null && status != 'ALL') queryParams['status'] = status;
      if (search != null && search.trim().isNotEmpty) queryParams['search'] = search.trim();
      if (classification != null && classification.isNotEmpty) {
        queryParams['classification'] = classification;
      }

      final resp = await _dio.get('/owner/companies', queryParameters: queryParams);
      return (resp.data as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Detalhes completos da empresa (com histórico de taxas e auditoria)
  Future<Map<String, dynamic>> getOwnerCompanyDetails(String companyId) async {
    try {
      final resp = await _dio.get('/owner/companies/$companyId');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Cadastrar nova empresa
  Future<Map<String, dynamic>> createOwnerCompany(
    Map<String, dynamic> data, {
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = Map<String, dynamic>.from(data);
      if (passwordConfirmation != null) body['passwordConfirmation'] = passwordConfirmation;

      final resp = await _dio.post(
        '/owner/companies',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Atualizar dados contratuais da empresa
  Future<Map<String, dynamic>> updateOwnerCompany(
    String companyId,
    Map<String, dynamic> data, {
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = Map<String, dynamic>.from(data);
      if (passwordConfirmation != null) body['passwordConfirmation'] = passwordConfirmation;

      final resp = await _dio.put(
        '/owner/companies/$companyId',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 25: Integrações exclusivas por empresa (Asaas/Serasa e Gemini) mascaradas
  Future<List<Map<String, dynamic>>> getSuperAdminCompaniesList() async {
    try {
      final resp = await _dio.get('/superadmin/companies');
      if (resp.data is List) {
        return (resp.data as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return [];
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 51: Exclusão definitiva de empresa via SuperAdmin (DELETE /api/superadmin/companies/:id)
  Future<Map<String, dynamic>> deleteCompanyAsSuperAdmin(String companyId) async {
    try {
      final resp = await _dio.delete('/superadmin/companies/$companyId');
      if (resp.data is Map) {
        return Map<String, dynamic>.from(resp.data as Map);
      }
      return {'success': true};
    } on DioException catch (e) {
      final data = e.response?.data;
      final backendMsg = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (backendMsg != null && backendMsg.isNotEmpty) {
        throw Exception(backendMsg);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 66/67: Listar administradores (COMPANY_ADMIN/ADMIN) de uma empresa via SuperAdmin
  Future<Map<String, dynamic>> getCompanyAdmins(String companyId) async {
    try {
      final resp = await _dio.get('/superadmin/companies/$companyId/admins');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      final data = e.response?.data;
      final backendMsg = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (backendMsg != null && backendMsg.isNotEmpty) {
        throw Exception(backendMsg);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 66/67: Criar administrador de uma empresa via SuperAdmin
  Future<Map<String, dynamic>> createCompanyAdmin(
    String companyId,
    Map<String, dynamic> payload,
  ) async {
    try {
      final resp = await _dio.post(
        '/superadmin/companies/$companyId/admins',
        data: payload,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      final data = e.response?.data;
      final backendMsg = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (backendMsg != null && backendMsg.isNotEmpty) {
        throw Exception(backendMsg);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 66/67: Atualizar nome, CPF, e-mail, senha ou status de administrador via SuperAdmin
  Future<Map<String, dynamic>> updateCompanyAdmin(
    String companyId,
    String userId,
    Map<String, dynamic> payload,
  ) async {
    try {
      final resp = await _dio.put(
        '/superadmin/companies/$companyId/admins/$userId',
        data: payload,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      final data = e.response?.data;
      final backendMsg = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (backendMsg != null && backendMsg.isNotEmpty) {
        throw Exception(backendMsg);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 66/67: Excluir ou desativar administrador de empresa via SuperAdmin
  Future<Map<String, dynamic>> deleteCompanyAdmin(
    String companyId,
    String userId,
  ) async {
    try {
      final resp = await _dio.delete(
        '/superadmin/companies/$companyId/admins/$userId',
      );
      if (resp.data is Map) {
        return Map<String, dynamic>.from(resp.data as Map);
      }
      return {'success': true};
    } on DioException catch (e) {
      final data = e.response?.data;
      final backendMsg = data is Map
          ? (data['error'] ?? data['message'])?.toString().trim()
          : null;
      if (backendMsg != null && backendMsg.isNotEmpty) {
        throw Exception(backendMsg);
      }
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminCompanyIntegrations(String companyId) async {
    try {
      final resp = await _dio.get('/superadmin/companies/$companyId/integrations');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveCompanyGeminiIntegration(
    String companyId, {
    String? apiKey,
    String? geminiModel,
    String? geminiFallbackModel,
    String? fallbackApiKey,
    bool clearFallbackKey = false,
    bool removeKey = false,
  }) async {
    try {
      final payload = <String, dynamic>{};
      if (removeKey) {
        payload['removeKey'] = true;
      } else if (apiKey != null && apiKey.trim().isNotEmpty) {
        payload['apiKey'] = apiKey.trim();
      }
      if (geminiModel != null) {
        payload['geminiModel'] = geminiModel.trim();
      }
      if (geminiFallbackModel != null) {
        payload['geminiFallbackModel'] = geminiFallbackModel.trim();
      }
      if (clearFallbackKey) {
        payload['clearFallbackKey'] = true;
      } else if (fallbackApiKey != null && fallbackApiKey.trim().isNotEmpty) {
        payload['fallbackApiKey'] = fallbackApiKey.trim();
      }
      final resp = await _dio.put(
        '/superadmin/companies/$companyId/integrations/gemini',
        data: payload,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> listCompanyGeminiModels(String companyId) async {
    try {
      final resp = await _dio.get(
        '/superadmin/companies/$companyId/integrations/gemini/models',
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> saveCompanyAsaasIntegration(
    String companyId, {
    required String? apiKey,
    String environment = 'SANDBOX',
    String? accountName,
    String? webhookToken,
    bool? removeWebhookToken,
  }) async {
    try {
      final resp = await _dio.put(
        '/superadmin/companies/$companyId/integrations/asaas',
        data: {
          'apiKey': apiKey,
          'environment': environment,
          if (accountName != null) 'accountName': accountName,
          if (webhookToken != null && webhookToken.trim().isNotEmpty)
            'webhookToken': webhookToken.trim(),
          if (removeWebhookToken == true) 'removeWebhookToken': true,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> testCompanyGeminiIntegration(String companyId) async {
    try {
      final resp = await _dio.post(
        '/superadmin/companies/$companyId/integrations/gemini/test',
        options: Options(receiveTimeout: const Duration(seconds: 90)),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Prévia de limpeza segura de empresas TEST_DEMO e candidatas legadas
  Future<Map<String, dynamic>> getTestDemoCleanupPreview() async {
    try {
      final resp = await _dio.get('/owner/companies/test-demo/cleanup-preview');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Exclusão definitiva de uma empresa classificada exclusivamente como TEST_DEMO
  Future<Map<String, dynamic>> deleteTestDemoCompany(
    String companyId, {
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      final effective = stepUpToken ?? this.stepUpToken;
      if (effective != null && effective.isNotEmpty) {
        headers['X-Step-Up-Token'] = effective;
      }
      final resp = await _dio.delete(
        '/owner/companies/$companyId',
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Exclusão definitiva em lote de empresas classificadas exclusivamente como TEST_DEMO
  Future<Map<String, dynamic>> purgeTestDemoCompanies(
    List<String> companyIds, {
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      final effective = stepUpToken ?? this.stepUpToken;
      if (effective != null && effective.isNotEmpty) {
        headers['X-Step-Up-Token'] = effective;
      }
      final resp = await _dio.post(
        '/owner/companies/test-demo/purge',
        data: {'companyIds': companyIds},
        options: Options(
          headers: headers,
          receiveTimeout: const Duration(seconds: 90),
        ),
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> testCompanyAsaasIntegration(
    String companyId, {
    String? environment,
  }) async {
    try {
      final resp = await _dio.post(
        '/superadmin/companies/$companyId/integrations/asaas/test',
        data: {
          if (environment != null) 'environment': environment,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminCompanyApiUsage(
    String companyId, {
    String? yearMonth,
  }) async {
    try {
      final resp = await _dio.get(
        '/superadmin/companies/$companyId/api-usage',
        queryParameters: {
          if (yearMonth != null && yearMonth.isNotEmpty) 'yearMonth': yearMonth,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateSuperAdminCompanyApiUsageLimits(
    String companyId, {
    int? geminiMonthlyLimitCalls,
    int? asaasMonthlyLimitCalls,
  }) async {
    try {
      final resp = await _dio.patch(
        '/superadmin/companies/$companyId/api-usage-limits',
        data: {
          if (geminiMonthlyLimitCalls != null) 'geminiMonthlyLimitCalls': geminiMonthlyLimitCalls,
          if (asaasMonthlyLimitCalls != null) 'asaasMonthlyLimitCalls': asaasMonthlyLimitCalls,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getMyCompanyApiUsage({String? yearMonth}) async {
    try {
      final resp = await _dio.get(
        '/integrations/usage',
        queryParameters: {
          if (yearMonth != null && yearMonth.isNotEmpty) 'yearMonth': yearMonth,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updateSuperAdminCompanySettings(
    String companyId,
    Map<String, dynamic> data,
  ) async {
    try {
      final resp = await _dio.put('/superadmin/companies/$companyId', data: data);
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminBillingOverview({
    String? competence,
    String? companyId,
  }) async {
    try {
      final resp = await _dio.get(
        '/superadmin/billing/overview',
        queryParameters: {
          if (competence != null) 'competence': competence,
          if (companyId != null) 'companyId': companyId,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getSuperAdminBillingPreview({
    required String companyId,
    String? competence,
  }) async {
    try {
      final resp = await _dio.get(
        '/superadmin/billing/preview',
        queryParameters: {
          'companyId': companyId,
          if (competence != null) 'competence': competence,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> startSuperAdminSupportLogin(
    String companyId, {
    String? reason,
  }) async {
    try {
      final resp = await _dio.post(
        '/superadmin/companies/$companyId/support-login',
        data: {
          if (reason != null) 'reason': reason,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<void> endSuperAdminSupportLogin() async {
    try {
      await _dio.post('/superadmin/support-logout');
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> getSessionStatus() async {
    try {
      final resp = await _dio.get('/auth/session');
      if (resp.data is Map) {
        return Map<String, dynamic>.from(resp.data as Map);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Configurar nova taxa de remuneração do Lumora com vigência
  Future<Map<String, dynamic>> setOwnerCompanyRate(
    String companyId, {
    required double ratePercentage,
    required DateTime effectiveFrom,
    required String reason,
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = <String, dynamic>{
        'ratePercentage': ratePercentage,
        'effectiveFrom': effectiveFrom.toIso8601String(),
        'reason': reason,
        if (passwordConfirmation != null) 'passwordConfirmation': passwordConfirmation,
      };

      final resp = await _dio.post(
        '/owner/companies/$companyId/rates',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Suspender ou Reativar Empresa
  Future<Map<String, dynamic>> setOwnerCompanyStatus(
    String companyId, {
    required String status,
    required String reason,
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = <String, dynamic>{
        'status': status,
        'reason': reason,
        if (passwordConfirmation != null) 'passwordConfirmation': passwordConfirmation,
      };

      final resp = await _dio.post(
        '/owner/companies/$companyId/status',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Trilha de auditoria contratual
  Future<List<Map<String, dynamic>>> getOwnerAuditLogs({
    String? companyId,
    int limit = 50,
    bool excludeTestExamples = false,
  }) async {
    try {
      final queryParams = <String, dynamic>{'limit': limit};
      if (companyId != null) queryParams['companyId'] = companyId;
      if (excludeTestExamples) queryParams['excludeTestExamples'] = 'true';

      final resp = await _dio.get('/owner/audit-logs', queryParameters: queryParams);
      return (resp.data as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Consulta de contrato próprio da empresa (COMPANY_ADMIN)
  Future<Map<String, dynamic>> getMyCompanyContract() async {
    try {
      final resp = await _dio.get('/owner/my-company-contract');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── ETAPA 2: CENTRAL DE INTEGRAÇÕES E APIS ───────────────────────────────────

  /// Catálogo de integrações suportadas
  Future<List<Map<String, dynamic>>> getIntegrationCatalogs() async {
    try {
      final resp = await _dio.get('/owner/integrations/catalogs');
      final list = resp.data['catalogs'] as List? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Lista integrações configuradas por empresa
  Future<List<Map<String, dynamic>>> getCompanyIntegrations(String companyId) async {
    try {
      final resp = await _dio.get('/owner/integrations/companies/$companyId');
      final list = resp.data['integrations'] as List? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Retorna payload completo das integrações da empresa (inclui sharedServices, consumo e overview)
  Future<Map<String, dynamic>> getCompanyIntegrationsPayload(String companyId) async {
    try {
      final resp = await _dio.get('/owner/integrations/companies/$companyId');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Visão geral consolidada de todas as empresas e consumo de APIs
  Future<Map<String, dynamic>> getPlatformIntegrationsOverview() async {
    try {
      final resp = await _dio.get('/owner/integrations/overview');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Busca histórico e tarifas confirmadas para uma empresa (Super Admin)
  Future<List<Map<String, dynamic>>> getCompanyTariffs(String companyId) async {
    try {
      final resp = await _dio.get('/owner/integrations/tariffs/$companyId');
      final list = (resp.data['tariffs'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Cadastra ou confirma tarifa para uma empresa (Super Admin)
  Future<Map<String, dynamic>> confirmCompanyTariff(Map<String, dynamic> data) async {
    try {
      final resp = await _dio.post('/owner/integrations/tariffs', data: data);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Detalhes de uma integração com auditoria recente
  Future<Map<String, dynamic>> getIntegrationDetails(String id) async {
    try {
      final resp = await _dio.get('/owner/integrations/$id');
      return Map<String, dynamic>.from(resp.data['integration'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Cadastrar nova integração para empresa (requer Step-Up Auth)
  Future<Map<String, dynamic>> createCompanyIntegration(
    Map<String, dynamic> data, {
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = Map<String, dynamic>.from(data);
      if (passwordConfirmation != null) body['passwordConfirmation'] = passwordConfirmation;

      final resp = await _dio.post(
        '/owner/integrations',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Rotacionar ou atualizar credencial criptografada no Vault (requer Step-Up Auth)
  Future<Map<String, dynamic>> rotateIntegrationCredentials(
    String id,
    String plainSecret, {
    String? reason,
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = <String, dynamic>{
        'plainSecret': plainSecret,
        if (reason != null) 'reason': reason,
        if (passwordConfirmation != null) 'passwordConfirmation': passwordConfirmation,
      };

      final resp = await _dio.post(
        '/owner/integrations/$id/credentials',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Atualizar status da integração (ACTIVE, DISABLED, TESTING, REVOKED) (requer Step-Up Auth)
  Future<Map<String, dynamic>> updateIntegrationStatus(
    String id,
    String status, {
    String? reason,
    String? stepUpToken,
    String? passwordConfirmation,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final body = <String, dynamic>{
        'status': status,
        if (reason != null) 'reason': reason,
        if (passwordConfirmation != null) 'passwordConfirmation': passwordConfirmation,
      };

      final resp = await _dio.post(
        '/owner/integrations/$id/status',
        data: body,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Testar conexão não destrutiva com o provedor
  Future<Map<String, dynamic>> testIntegrationConnection(String id) async {
    try {
      final resp = await _dio.post('/owner/integrations/$id/test');
      return Map<String, dynamic>.from(resp.data['testResult'] ?? {});
    } on DioException catch (e) {
      if (e.response?.statusCode == 422 &&
          e.response?.data is Map &&
          e.response?.data['testResult'] != null) {
        return Map<String, dynamic>.from(e.response!.data['testResult']);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Histórico de consumo e métricas
  Future<List<Map<String, dynamic>>> getIntegrationUsage(String id) async {
    try {
      final resp = await _dio.get('/owner/integrations/$id/usage');
      final list = resp.data['usage'] as List? ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Executar homologação oficial no Asaas Sandbox (exige Step-Up Auth)
  Future<Map<String, dynamic>> runAsaasSandboxHomologation({
    required String companyId,
    String? sandboxApiKey,
    String? webhookToken,
    bool? forceSimulation,
    String? stepUpToken,
  }) async {
    try {
      final resp = await _dio.post(
        '/owner/integrations/sandbox/run-homologation',
        data: {
          'companyId': companyId,
          if (sandboxApiKey != null) 'sandboxApiKey': sandboxApiKey,
          if (webhookToken != null) 'webhookToken': webhookToken,
          if (forceSimulation != null) 'forceSimulation': forceSimulation,
        },
        options: stepUpToken != null
            ? Options(headers: {'x-step-up-token': stepUpToken})
            : null,
      );
      return Map<String, dynamic>.from(resp.data['report'] ?? {});
    } on DioException catch (e) {
      if (e.response?.statusCode == 422 &&
          e.response?.data is Map &&
          e.response?.data['report'] != null) {
        return Map<String, dynamic>.from(e.response!.data['report']);
      }
      throw Exception(_extractError(e));
    }
  }

  /// Atualizar parâmetros não-secretos e metadados de configuração (requer Step-Up Auth)
  Future<Map<String, dynamic>> updateIntegrationMetadata(
    String id,
    Map<String, dynamic> data, {
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;

      final resp = await _dio.put(
        '/owner/integrations/$id',
        data: data,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Obter relatório de prontidão para entrada futura em modo LIVE
  // ── ETAPA 3: FATURAMENTO VARIÁVEL LUMORA, AUDITORIA OPERACIONAL E CUSTOS ─────

  /// Consulta somente-leitura do demonstrativo da própria empresa (sem PII, sem links de checkout)
  Future<Map<String, dynamic>> getMyCompanyStatements({String? competence}) async {
    try {
      final resp = await _dio.get(
        '/owner/my-company-statements',
        queryParameters: competence != null && competence.isNotEmpty
            ? {'competence': competence}
            : null,
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Detalhe por competência do demonstrativo da própria empresa
  Future<Map<String, dynamic>> getMyCompanyStatementDetail(String competence) async {
    try {
      final resp = await _dio.get('/owner/my-company-statements/$competence');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Lista geral de demonstrativos e prévias na Central do Proprietário
  Future<Map<String, dynamic>> getOwnerBillingStatements({
    String? competence,
    String? companyId,
    String? status,
  }) async {
    try {
      final query = <String, dynamic>{};
      if (competence != null && competence.isNotEmpty) query['competence'] = competence;
      if (companyId != null && companyId.isNotEmpty) query['companyId'] = companyId;
      if (status != null && status.isNotEmpty && status != 'ALL') query['status'] = status;
      final resp = await _dio.get('/owner/billing/statements', queryParameters: query);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Prévia detalhada ou demonstrativo fechado de uma empresa e competência
  Future<Map<String, dynamic>> getOwnerStatementPreview({
    required String companyId,
    required String competence,
  }) async {
    try {
      final resp = await _dio.get(
        '/owner/billing/statements/preview',
        queryParameters: {'companyId': companyId, 'competence': competence},
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Fechamento único e idempotente do demonstrativo mensal (requer Step-Up Auth)
  Future<Map<String, dynamic>> closeOwnerMonthlyStatement({
    required String companyId,
    required String competence,
    String? notes,
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;
      final resp = await _dio.post(
        '/owner/billing/statements/close',
        data: {
          'companyId': companyId,
          'competence': competence,
          if (notes != null && notes.isNotEmpty) 'notes': notes,
        },
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Registrar crédito proporcional de devolução/cancelamento ou ajuste manual (requer Step-Up Auth)
  Future<Map<String, dynamic>> recordOwnerStatementAdjustment({
    required Map<String, dynamic> payload,
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;
      final resp = await _dio.post(
        '/owner/billing/statements/adjustments',
        data: payload,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Registrar conciliação manual externa B2B de demonstrativo (sem checkout in-app; requer Step-Up Auth)
  Future<Map<String, dynamic>> recordOwnerStatementPayment({
    required String statementId,
    required Map<String, dynamic> payload,
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;
      final resp = await _dio.post(
        '/owner/billing/statements/$statementId/payments',
        data: payload,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Trilha de auditoria operacional geral (7 domínios, PII mascarada por padrão)
  Future<Map<String, dynamic>> getOwnerOperationalAudit({
    String? companyId,
    String? category,
    String? entityReference,
    bool includeSimulation = false,
    int limit = 100,
  }) async {
    try {
      final query = <String, dynamic>{
        'limit': limit,
        'includeSimulation': includeSimulation.toString(),
      };
      if (companyId != null && companyId.isNotEmpty) query['companyId'] = companyId;
      if (category != null && category.isNotEmpty && category != 'ALL') query['category'] = category;
      if (entityReference != null && entityReference.isNotEmpty) {
        query['entityReference'] = entityReference;
      }
      final resp = await _dio.get('/owner/billing/operational-audit', queryParameters: query);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Fila de revisão administrativa de inconsistências (não-acusatória)
  Future<Map<String, dynamic>> getOwnerReviewAlerts({
    String? companyId,
    String? status,
    bool includeSimulation = false,
    int limit = 100,
  }) async {
    try {
      final query = <String, dynamic>{
        'limit': limit,
        'includeSimulation': includeSimulation.toString(),
      };
      if (companyId != null && companyId.isNotEmpty) query['companyId'] = companyId;
      if (status != null && status.isNotEmpty && status != 'ALL') query['status'] = status;
      final resp = await _dio.get('/owner/billing/review-alerts', queryParameters: query);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Resolver alerta de revisão administrativa (requer Step-Up Auth)
  Future<Map<String, dynamic>> resolveOwnerReviewAlert({
    required String alertId,
    required String status,
    required String reviewNotes,
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;
      final resp = await _dio.post(
        '/owner/billing/review-alerts/$alertId/resolve',
        data: {
          'status': status,
          'reviewNotes': reviewNotes,
        },
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Painel consolidado de custos verificados da plataforma, rateio e margem real/estimada
  Future<Map<String, dynamic>> getOwnerCostsAndMargin({
    required String competence,
    bool includeSimulation = false,
  }) async {
    try {
      final resp = await _dio.get(
        '/owner/billing/costs-and-margin',
        queryParameters: {
          'competence': competence,
          'includeSimulation': includeSimulation.toString(),
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Lançar custo da plataforma com origem verificável (requer Step-Up Auth)
  Future<Map<String, dynamic>> recordOwnerPlatformCost({
    required Map<String, dynamic> payload,
    String? stepUpToken,
  }) async {
    try {
      final headers = <String, dynamic>{};
      if (stepUpToken != null) headers['X-Step-Up-Token'] = stepUpToken;
      final resp = await _dio.post(
        '/owner/billing/costs',
        data: payload,
        options: Options(headers: headers),
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Status das travas de políticas das lojas (Google Play & Apple App Store)
  Future<Map<String, dynamic>> getOwnerStorePoliciesStatus() async {
    try {
      final resp = await _dio.get('/owner/billing/store-policies-status');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getAsaasLiveReadinessReport({String? companyId}) async {
    try {
      final resp = await _dio.get(
        '/owner/integrations/sandbox/readiness-report',
        queryParameters: companyId != null ? {'companyId': companyId} : null,
      );
      return Map<String, dynamic>.from(resp.data['readinessReport'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // =========================================================================
  // ETAPA 4: CENTRAL DE SUPORTE, INDICADORES E CONTINUIDADE (EMPRESA & PROPRIETÁRIO)
  // =========================================================================

  /// Listar chamados da empresa
  Future<List<Map<String, dynamic>>> getSupportTickets({
    String? status,
    String? priority,
    String? category,
    String? search,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (status != null && status != 'ALL') q['status'] = status;
      if (priority != null && priority != 'ALL') q['priority'] = priority;
      if (category != null && category != 'ALL') q['category'] = category;
      if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
      final resp = await _dio.get('/support/tickets', queryParameters: q);
      final list = (resp.data['tickets'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Obter detalhes do chamado da empresa
  Future<Map<String, dynamic>> getSupportTicketDetails(String ticketId) async {
    try {
      final resp = await _dio.get('/support/tickets/' + ticketId);
      return Map<String, dynamic>.from(resp.data['ticket'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Criar chamado de suporte pela empresa/operador
  Future<Map<String, dynamic>> createSupportTicket(Map<String, dynamic> data) async {
    try {
      final resp = await _dio.post('/support/tickets', data: data);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Adicionar mensagem ao chamado pela empresa
  Future<Map<String, dynamic>> addSupportTicketMessage(
    String ticketId,
    String message,
  ) async {
    try {
      final resp = await _dio.post(
        '/support/tickets/' + ticketId + '/messages',
        data: {'message': message},
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Listar solicitações de suporte pendentes de autorização da empresa
  Future<List<Map<String, dynamic>>> getPendingSupportGrants() async {
    try {
      final resp = await _dio.get('/support/grants/pending');
      final list = (resp.data['grants'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Empresa autoriza formalmente acesso de suporte técnico
  Future<Map<String, dynamic>> approveSupportGrant(String grantId) async {
    try {
      final resp = await _dio.post('/support/grants/' + grantId + '/approve');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Empresa revoga imediatamente acesso de suporte técnico
  Future<Map<String, dynamic>> revokeSupportGrant(
    String grantId, {
    String? reason,
  }) async {
    try {
      final resp = await _dio.post(
        '/support/grants/' + grantId + '/revoke',
        data: {'reason': reason ?? 'Revogado pelo usuário'},
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // ── Proprietário / Técnico Lumora ─────────────────────────────────────────

  /// Proprietário lista chamados de todas as empresas
  Future<List<Map<String, dynamic>>> getOwnerSupportTickets({
    String? companyId,
    String? status,
    String? priority,
    String? search,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (companyId != null && companyId != 'ALL') q['companyId'] = companyId;
      if (status != null && status != 'ALL') q['status'] = status;
      if (priority != null && priority != 'ALL') q['priority'] = priority;
      if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
      final resp = await _dio.get('/owner/support/tickets', queryParameters: q);
      final list = (resp.data['tickets'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Detalhes do chamado para a equipe do proprietário (com notas internas)
  Future<Map<String, dynamic>> getOwnerSupportTicketDetails(String ticketId) async {
    try {
      final resp = await _dio.get('/owner/support/tickets/' + ticketId);
      return Map<String, dynamic>.from(resp.data['ticket'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Adicionar mensagem ou nota técnica interna ao chamado
  Future<Map<String, dynamic>> addOwnerSupportTicketMessage(
    String ticketId,
    String message, {
    bool isInternalNote = false,
  }) async {
    try {
      final resp = await _dio.post(
        '/owner/support/tickets/' + ticketId + '/messages',
        data: {
          'message': message,
          'isInternalNote': isInternalNote,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Atualizar status do chamado e atribuir técnico responsável
  Future<Map<String, dynamic>> updateOwnerSupportTicketStatus(
    String ticketId, {
    required String status,
    String? assignedToUserId,
    String? assignedToName,
  }) async {
    try {
      final resp = await _dio.post(
        '/owner/support/tickets/' + ticketId + '/status',
        data: {
          'status': status,
          'assignedToUserId': assignedToUserId,
          'assignedToName': assignedToName,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Técnico solicita concessão de acesso de suporte a uma empresa
  Future<Map<String, dynamic>> requestOwnerSupportGrant({
    required String companyId,
    String? ticketId,
    required String scope,
    required String reason,
    int durationMinutes = 60,
  }) async {
    try {
      final resp = await _dio.post(
        '/owner/support/grants/request',
        data: {
          'companyId': companyId,
          'ticketId': ticketId,
          'scope': scope,
          'reason': reason,
          'durationMinutes': durationMinutes,
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Listar concessões de acesso de suporte
  Future<List<Map<String, dynamic>>> getOwnerSupportGrants({
    String? companyId,
    String? status,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (companyId != null && companyId != 'ALL') q['companyId'] = companyId;
      if (status != null && status != 'ALL') q['status'] = status;
      final resp = await _dio.get('/owner/support/grants', queryParameters: q);
      final list = (resp.data['grants'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Técnico reivindica token de sessão de suporte autorizada pela empresa
  Future<Map<String, dynamic>> claimOwnerSupportSessionToken(String grantId) async {
    try {
      final resp = await _dio.post('/owner/support/grants/' + grantId + '/claim-session');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Métricas operacionais agregadas (fichas, vendas, contratos, falhas Asaas)
  Future<Map<String, dynamic>> getOwnerOperationalMetrics({String? companyId}) async {
    try {
      final q = <String, dynamic>{};
      if (companyId != null && companyId != 'ALL') q['companyId'] = companyId;
      final resp = await _dio.get('/owner/support/operational-metrics', queryParameters: q);
      return Map<String, dynamic>.from(resp.data['metrics'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Status de continuidade de negócio e recuperação de desastres (DR)
  Future<Map<String, dynamic>> getOwnerContinuityStatus() async {
    try {
      final resp = await _dio.get('/owner/support/continuity/status');
      return Map<String, dynamic>.from(resp.data['continuity'] ?? {});
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Listar alertas internos operacionais
  Future<List<Map<String, dynamic>>> getOwnerInternalAlerts({
    String? companyId,
    bool acknowledged = false,
  }) async {
    try {
      final q = <String, dynamic>{
        'acknowledged': acknowledged.toString(),
      };
      if (companyId != null && companyId != 'ALL') q['companyId'] = companyId;
      final resp = await _dio.get('/owner/support/internal-alerts', queryParameters: q);
      final list = (resp.data['alerts'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Reconhecer alerta interno operacional
  Future<Map<String, dynamic>> acknowledgeOwnerInternalAlert(String alertId) async {
    try {
      final resp = await _dio.post('/owner/support/internal-alerts/' + alertId + '/ack');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Enviar telemetria operacional mínima do aparelho para o servidor
  Future<Map<String, dynamic>> reportDeviceTelemetry(Map<String, dynamic> payload) async {
    try {
      final resp = await _dio.post('/app/telemetry', data: payload);
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  ApiException _extractApiException(DioException e) {
    final status = e.response?.statusCode;
    String? errCode;
    String message = _extractError(e);

    if (e.response?.data is Map) {
      final map = e.response!.data as Map;
      if (map['error'] is String) errCode = map['error'];
      if (map['message'] is String && (map['message'] as String).trim().isNotEmpty) {
        message = map['message'];
      }
    }

    return ApiException(
      message: message,
      statusCode: status,
      errorCode: errCode,
      details: e.response?.data,
    );
  }

  /// Listar chamados na sessão técnica autorizada
  Future<List<Map<String, dynamic>>> getTechnicalSessionTickets() async {
    try {
      final resp = await _dio.get('/support/session/tickets');
      final list = (resp.data['tickets'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Obter métricas operacionais e telemetria na sessão técnica autorizada
  Future<Map<String, dynamic>> getTechnicalSessionMetrics() async {
    try {
      final resp = await _dio.get('/support/session/metrics');
      return Map<String, dynamic>.from(resp.data['metrics'] ?? {});
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Listar alertas operacionais na sessão técnica autorizada
  Future<List<Map<String, dynamic>>> getTechnicalSessionAlerts() async {
    try {
      final resp = await _dio.get('/support/session/alerts');
      final list = (resp.data['alerts'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Reconhecer alerta operacional na sessão técnica autorizada
  Future<Map<String, dynamic>> acknowledgeTechnicalSessionAlert(String alertId) async {
    try {
      final resp = await _dio.post('/support/session/alerts/' + alertId + '/ack');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Listar integrações na sessão técnica autorizada (requer INTEGRATION_DEBUG)
  Future<List<Map<String, dynamic>>> getTechnicalSessionIntegrations() async {
    try {
      final resp = await _dio.get('/support/session/integrations');
      final list = (resp.data['integrations'] as List?) ?? [];
      return list.map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Testar conexão de integração na sessão técnica autorizada (requer INTEGRATION_DEBUG)
  Future<Map<String, dynamic>> testTechnicalSessionIntegration(String integrationId) async {
    try {
      final resp = await _dio.post('/support/session/integrations/' + integrationId + '/test');
      return Map<String, dynamic>.from(resp.data['testResult'] ?? resp.data);
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Responder chamado na sessão técnica autorizada
  Future<Map<String, dynamic>> addTechnicalSessionTicketMessage(String ticketId, String message) async {
    try {
      final resp = await _dio.post('/support/session/tickets/' + ticketId + '/messages', data: {'message': message});
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Lista vendedores ativos e desbloqueados da mesma empresa para troca direta de books
  Future<List<Map<String, dynamic>>> getPeerExchangeSellers() async {
    try {
      final resp = await _dio.get('/books/peer-exchange/sellers');
      if (resp.data is List) {
        return List<Map<String, dynamic>>.from(
          (resp.data as List).map((e) => Map<String, dynamic>.from(e)),
        );
      }
      return [];
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Executa troca direta de books entre vendedores ativos da mesma empresa sem aprovação prévia do Admin,
  /// mediante validação autenticada da credencial/senha do vendedor parceiro
  Future<Map<String, dynamic>> executePeerBookExchange({
    required String targetSellerId,
    required String partnerPassword,
    required List<String> clientIds,
    String? partnerLogin,
    List<String>? counterClientIds,
    String? reason,
  }) async {
    try {
      final resp = await _dio.post(
        '/books/peer-exchange',
        data: {
          'targetSellerId': targetSellerId,
          'partnerPassword': partnerPassword,
          'clientIds': clientIds,
          if (partnerLogin != null && partnerLogin.trim().isNotEmpty)
            'partnerLogin': partnerLogin.trim(),
          if (counterClientIds != null && counterClientIds.isNotEmpty)
            'counterClientIds': counterClientIds,
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        },
      );
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  /// Consulta trilha completa de rastreamento e trocas de um book/ficha
  Future<Map<String, dynamic>> getBookTrackingHistory(String clientId) async {
    try {
      final resp = await _dio.get('/books/$clientId/history');
      return Map<String, dynamic>.from(resp.data);
    } on DioException catch (e) {
      throw _extractApiException(e);
    }
  }

  // =========================================================================
  // ETAPA 69/70: EXCEÇÃO DE PREÇO MÍNIMO (ONLINE + CRUD DE PIN OFFLINE 6 DÍGITOS)
  // =========================================================================

  Future<Map<String, dynamic>> requestPriceOverride({
    required String clientId,
    required int bookQuantity,
    required double requestedValue,
    required String reason,
  }) async {
    try {
      final resp = await _dio.post('/sales/price-override/request', data: {
        'clientId': clientId,
        'bookQuantity': bookQuantity,
        'requestedValue': requestedValue,
        'reason': reason,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<Map<String, dynamic>>> getPriceOverrideRequests({
    String? status,
    String? clientId,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (status != null && status.isNotEmpty && status != 'ALL') {
        q['status'] = status;
      }
      if (clientId != null && clientId.isNotEmpty) {
        q['clientId'] = clientId;
      }
      final resp = await _dio.get('/sales/price-override/requests', queryParameters: q);
      final list = (resp.data is Map ? resp.data['requests'] : null) as List? ?? [];
      return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> reviewPriceOverrideRequest(
    String requestId, {
    required String decision, // APPROVED | REJECTED
    String? rejectionReason,
  }) async {
    try {
      final resp = await _dio.post('/sales/price-override/$requestId/review', data: {
        'decision': decision,
        if (rejectionReason != null && rejectionReason.trim().isNotEmpty)
          'rejectionReason': rejectionReason.trim(),
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> generatePriceOverridePin({
    required String fichaCode,
    required int bookQuantity,
    required double authorizedValue,
    required String reason,
  }) async {
    try {
      final resp = await _dio.post('/sales/price-override/generate-pin', data: {
        'fichaCode': fichaCode.trim(),
        'bookQuantity': bookQuantity,
        'authorizedValue': authorizedValue,
        'reason': reason.trim(),
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> updatePriceOverridePin(
    String requestId, {
    int? bookQuantity,
    double? authorizedValue,
    String? reason,
  }) async {
    try {
      final resp = await _dio.put('/sales/price-override/$requestId', data: {
        if (bookQuantity != null) 'bookQuantity': bookQuantity,
        if (authorizedValue != null) 'authorizedValue': authorizedValue,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> deletePriceOverridePin(
    String requestId, {
    String? reason,
  }) async {
    try {
      final resp = await _dio.delete(
        '/sales/price-override/$requestId',
        data: reason != null && reason.trim().isNotEmpty ? {'reason': reason.trim()} : null,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // =========================================================================
  // ETAPA 69/70: VALE FUNCIONÁRIO UNIFICADO (SOLICITAÇÃO, APROVAÇÃO E ASSINATURA)
  // =========================================================================

  Future<Map<String, dynamic>> getUnifiedStaffAdvances({
    String? role,
    String? status,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (role != null && role.isNotEmpty && role != 'ALL') q['role'] = role;
      if (status != null && status.isNotEmpty && status != 'ALL') q['status'] = status;
      final resp = await _dio.get('/advances/staff', queryParameters: q);
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> requestStaffAdvance({
    required double amount,
    required String description,
    String? signatureDataUrl,
    String category = 'SALARY_ADVANCE',
  }) async {
    try {
      final resp = await _dio.post('/advances/request', data: {
        'amount': amount,
        'amountCents': (amount * 100).round(),
        'category': category,
        'notes': description.trim(),
        if (signatureDataUrl != null && signatureDataUrl.isNotEmpty)
          'signatureBase64': signatureDataUrl,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> approveStaffAdvance(
    String entryId, {
    required bool approve,
    String? rejectionReason,
  }) async {
    try {
      final resp = await _dio.post('/advances/$entryId/approve', data: {
        'decision': approve ? 'APPROVED' : 'REJECTED',
        if (rejectionReason != null && rejectionReason.trim().isNotEmpty)
          'rejectionReason': rejectionReason.trim(),
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> signStaffAdvance(
    String entryId, {
    required String signatureDataUrl,
    String signatureMode = 'REMOTE_STAFF_APP',
  }) async {
    try {
      final resp = await _dio.post('/advances/$entryId/sign', data: {
        'signatureBase64': signatureDataUrl,
        'signatureMode': signatureMode,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  // =========================================================================
  // ETAPA 69/70: FECHAMENTO MENSAL, MULTAS/DESCONTOS, REPASSE ESPÉCIE & PDFs 365D
  // =========================================================================

  Future<Map<String, dynamic>> getMonthlyClosingOverview({
    String? cycleKey,
    String? role,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (cycleKey != null && cycleKey.isNotEmpty) q['cycleKey'] = cycleKey;
      if (role != null && role.isNotEmpty) q['role'] = role;
      final resp = await _dio.get(
        '/monthly-closing/overview',
        queryParameters: q.isEmpty ? null : q,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getMyMonthlyExtract({String? cycleKey}) async {
    try {
      final resp = await _dio.get(
        '/monthly-closing/my-extract',
        queryParameters:
            (cycleKey != null && cycleKey.isNotEmpty) ? {'cycleKey': cycleKey} : null,
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> closeMonthlyStaffCycle({
    required String staffUserId,
    String? cycleKey,
    String? paymentMethod, // PIX | BANK_ACCOUNT | CASH | NONE
    String? paymentReference,
    String? notes,
  }) async {
    try {
      final payNoteParts = <String>[
        if (paymentMethod != null && paymentMethod.isNotEmpty && paymentMethod != 'NONE')
          'Meio: $paymentMethod',
        if (paymentReference != null && paymentReference.trim().isNotEmpty)
          'Ref: ${paymentReference.trim()}',
      ];
      final resp = await _dio.post('/monthly-closing/close', data: {
        'userId': staffUserId,
        if (cycleKey != null && cycleKey.isNotEmpty) 'cycleKey': cycleKey,
        if (payNoteParts.isNotEmpty) 'paymentNote': payNoteParts.join(' • '),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        'idempotencyKey':
            'mc_${staffUserId}_${cycleKey ?? 'cur'}_${DateTime.now().millisecondsSinceEpoch}',
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> createMonthlyAdjustment({
    required String staffUserId,
    required String type, // DEDUCTION | BONUS
    required String category, // TRAFFIC_FINE | VEHICLE_DAMAGE | EQUIPMENT_LOSS | OTHER_DEDUCTION | BONUS
    required double amount,
    required String description,
    String? cycleKey,
    String? signatureDataUrl,
  }) async {
    try {
      final resp = await _dio.post('/monthly-closing/adjustments', data: {
        'userId': staffUserId,
        'type': type,
        'category': category,
        'amount': amount,
        'amountCents': (amount * 100).round(),
        'description': description.trim(),
        if (cycleKey != null && cycleKey.isNotEmpty) 'cycleKey': cycleKey,
        if (signatureDataUrl != null && signatureDataUrl.isNotEmpty)
          'signatureBase64': signatureDataUrl,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> signMonthlyAdjustment(
    String adjustmentId, {
    required String signatureDataUrl,
  }) async {
    try {
      final resp = await _dio.post(
        '/monthly-closing/adjustments/$adjustmentId/sign',
        data: {'signatureBase64': signatureDataUrl},
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<void> deleteMonthlyAdjustment(String adjustmentId) async {
    try {
      await _dio.delete('/monthly-closing/adjustments/$adjustmentId');
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> getPendingStaffSignatures() async {
    try {
      final resp = await _dio.get('/monthly-closing/pending-signatures');
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Map<String, dynamic>> submitDailyCashRepasse({
    required double cashTotal,
    required double amountTransferred,
    required String mode, // DEPOSIT_RECEIPT | CONVERT_TO_ADVANCE | MIXED
    String? date,
    String? receiptUrl,
    String? notes,
    String? signatureDataUrl,
  }) async {
    try {
      final expectedCents = (cashTotal * 100).round();
      final transferredCents =
          mode == 'CONVERT_TO_ADVANCE' ? 0 : (amountTransferred * 100).round();
      final retainedCents = (expectedCents - transferredCents).clamp(0, expectedCents);
      final resp = await _dio.post('/monthly-closing/cash-repasse', data: {
        'expectedCashCents': expectedCents,
        'transferredCents': transferredCents,
        'retainedAsAdvanceCents': retainedCents,
        if (date != null && date.isNotEmpty) 'referenceDate': date,
        if (receiptUrl != null && receiptUrl.isNotEmpty) 'receiptUrl': receiptUrl,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        if (signatureDataUrl != null && signatureDataUrl.isNotEmpty)
          'signatureBase64': signatureDataUrl,
      });
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  /// Etapa 73: Admin aprova ou rejeita comprovante de repasse diário em espécie (100%)
  Future<Map<String, dynamic>> reviewDailyCashRepasse(
    String proofId, {
    required String status, // APPROVED | REJECTED
    String? reviewNote,
  }) async {
    try {
      final resp = await _dio.post(
        '/monthly-closing/cash-repasse/$proofId/review',
        data: {
          'decision': status.trim().toUpperCase(),
          if (reviewNote != null && reviewNote.trim().isNotEmpty)
            'reason': reviewNote.trim(),
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<List<Map<String, dynamic>>> getStoredFinancialPdfs({
    String? from,
    String? to,
    String? staffUserId,
    String? documentType,
  }) async {
    try {
      final q = <String, dynamic>{};
      if (from != null && from.isNotEmpty) q['startDate'] = from;
      if (to != null && to.isNotEmpty) q['endDate'] = to;
      if (staffUserId != null && staffUserId.isNotEmpty && staffUserId != 'ALL') {
        q['userId'] = staffUserId;
      }
      if (documentType != null && documentType.isNotEmpty && documentType != 'ALL') {
        q['documentType'] = documentType;
      }
      final resp = await _dio.get('/monthly-closing/pdfs', queryParameters: q);
      final list = (resp.data is Map
              ? (resp.data['documents'] ?? resp.data['pdfs'])
              : null) as List? ??
          [];
      return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }

  Future<Uint8List> downloadStoredFinancialPdfBytes(String pdfId) async {
    try {
      final resp = await _dio.get<List<int>>(
        '/monthly-closing/pdfs/$pdfId/download',
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = resp.data;
      if (bytes == null || bytes.isEmpty) {
        throw Exception('PDF vazio retornado pelo servidor.');
      }
      return Uint8List.fromList(bytes);
    } on DioException catch (e) {
      throw Exception(_extractError(e));
    }
  }
}
