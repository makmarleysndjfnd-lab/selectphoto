import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'fullscreen_signature_screen.dart';

/// Unified signature collection field that opens [FullscreenSignatureScreen]
/// and renders either the collect CTA or the signed preview with retake/clear actions.
class SignatureCollectorField extends StatelessWidget {
  final Uint8List? signatureBytes;
  final ValueChanged<Uint8List?> onChanged;
  final String collectLabel;
  final String retakeLabel;
  final String fullscreenTitle;
  final String fullscreenInstructions;
  final Color accentColor;
  final Color buttonBackgroundColor;
  final String? emptyHelperText;

  const SignatureCollectorField({
    super.key,
    required this.signatureBytes,
    required this.onChanged,
    this.collectLabel = 'Coletar Assinatura do Cliente',
    this.retakeLabel = 'Refazer Assinatura',
    this.fullscreenTitle = 'Assinatura do Cliente',
    this.fullscreenInstructions =
        'Peça ao cliente para assinar livremente na área branca abaixo.',
    this.accentColor = const Color(0xFF4FC3F7),
    this.buttonBackgroundColor = const Color(0xFF1A2535),
    this.emptyHelperText,
  });

  Future<void> _openFullscreen(BuildContext context) async {
    final result = await Navigator.of(context).push<Uint8List?>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => FullscreenSignatureScreen(
          title: fullscreenTitle,
          instructions: fullscreenInstructions,
        ),
      ),
    );
    if (result != null && result.isNotEmpty && context.mounted) {
      onChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = signatureBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF10B981), width: 2),
            ),
            child: Column(
              children: [
                SizedBox(
                  height: 110,
                  width: double.infinity,
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 4),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle_rounded,
                        color: Color(0xFF10B981), size: 15),
                    SizedBox(width: 5),
                    Text(
                      'Assinatura coletada',
                      style: TextStyle(
                        color: Color(0xFF047857),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openFullscreen(context),
                  icon: Icon(Icons.draw_rounded, color: accentColor, size: 18),
                  label: Text(
                    retakeLabel,
                    style: TextStyle(
                        color: accentColor, fontWeight: FontWeight.bold),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: accentColor, width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Limpar Assinatura',
                onPressed: () => onChanged(null),
                icon: const Icon(Icons.delete_outline_rounded,
                    color: Colors.white54),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => _openFullscreen(context),
            icon: const Icon(Icons.draw_rounded, size: 22),
            label: Text(
              collectLabel,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: buttonBackgroundColor,
              foregroundColor: accentColor,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: accentColor.withOpacity(0.55)),
              ),
            ),
          ),
        ),
        if (emptyHelperText != null) ...[
          const SizedBox(height: 6),
          Center(
            child: Text(
              emptyHelperText!,
              style: const TextStyle(color: Colors.white38, fontSize: 11),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }
}
