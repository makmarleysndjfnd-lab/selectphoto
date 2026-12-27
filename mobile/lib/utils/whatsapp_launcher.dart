import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class WhatsAppLauncher {
  /// Normaliza telefones brasileiros removendo símbolos e zeros à esquerda,
  /// garantindo o DDI 55 para números com DDD (10 ou 11 dígitos).
  static String normalizeBrazilPhone(String? raw) {
    if (raw == null) return '';
    var digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';

    // Remove zeros iniciais de discagem (ex: 061..., 0055...)
    digits = digits.replaceFirst(RegExp(r'^0+'), '');
    if (digits.isEmpty) return '';

    if (digits.startsWith('55') && (digits.length == 12 || digits.length == 13)) {
      return digits;
    }
    if (digits.length == 10 || digits.length == 11) {
      return '55$digits';
    }
    if (!digits.startsWith('55') && digits.length >= 8 && digits.length <= 9) {
      return '55$digits';
    }
    return digits;
  }

  /// Abre o WhatsApp diretamente via deep link `whatsapp://send` com fallback
  /// automático para `https://wa.me/` e `https://api.whatsapp.com/send`,
  /// sem depender de `canLaunchUrl` (evita falso-negativo no Android 11+).
  static Future<bool> open({
    BuildContext? context,
    String? phone,
    String? text,
    bool copyTextOnFail = false,
    String errorMessage = 'Não foi possível abrir o WhatsApp no aparelho.',
  }) async {
    final normalizedPhone = normalizeBrazilPhone(phone);
    final trimmedText = text?.trim() ?? '';
    final encodedText = trimmedText.isNotEmpty ? Uri.encodeComponent(trimmedText) : '';

    final List<Uri> candidates = [];
    if (normalizedPhone.isNotEmpty) {
      final textSuffix = encodedText.isNotEmpty ? '&text=$encodedText' : '';
      final waMeSuffix = encodedText.isNotEmpty ? '?text=$encodedText' : '';
      candidates.add(Uri.parse('whatsapp://send?phone=$normalizedPhone$textSuffix'));
      candidates.add(Uri.parse('https://wa.me/$normalizedPhone$waMeSuffix'));
      candidates.add(Uri.parse('https://api.whatsapp.com/send?phone=$normalizedPhone$textSuffix'));
    } else if (encodedText.isNotEmpty) {
      candidates.add(Uri.parse('whatsapp://send?text=$encodedText'));
      candidates.add(Uri.parse('https://wa.me/?text=$encodedText'));
      candidates.add(Uri.parse('https://api.whatsapp.com/send?text=$encodedText'));
    } else {
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Telefone inválido ou não informado.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return false;
    }

    for (final uri in candidates) {
      try {
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) {
          return true;
        }
      } catch (_) {
        // Tenta o próximo fallback (WhatsApp nativo -> wa.me -> api.whatsapp.com)
      }
    }

    if (copyTextOnFail && trimmedText.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: trimmedText));
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Texto copiado! Envie ao cliente pelo seu app de mensagens.'),
            backgroundColor: Color(0xFF38BDF8),
          ),
        );
      }
      return false;
    }

    if (context != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errorMessage),
          backgroundColor: Colors.red,
        ),
      );
    }
    return false;
  }
}
