import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/l10n.dart';

class QrMatrixView extends StatelessWidget {
  final String data;
  final double size;
  const QrMatrixView({super.key, required this.data, this.size = 196});

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final image = QrImage(qrCode);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor(context)),
      ),
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  const _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    if (count <= 0) return;
    final module = size.width / count;
    final paint = Paint()..color = const Color(0xFF101C18);
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(
              col * module,
              row * module,
              module + 0.2,
              module + 0.2,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter old) => false;
}

Future<void> showHandoverQrDialog(
  BuildContext context,
  Json response,
  AppStrings s,
) async {
  final code = (response['handoverCode'] ?? '').toString();
  final payload = (response['handoverPayload'] ?? code).toString();
  final receipt = response['receipt'] is Json
      ? response['receipt'] as Json
      : null;
  final expiresAt = (receipt?['handoverCodeExpiresAt'] ?? '').toString();
  if (code.isEmpty || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(s.handoverQrTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrMatrixView(data: payload),
            const SizedBox(height: 14),
            Text(
              s.handoverQrHint,
              textAlign: TextAlign.center,
              style: TextStyle(color: mutedColor(dialogContext), fontSize: 13),
            ),
            const SizedBox(height: 10),
            SelectableText(
              code,
              style: Theme.of(
                dialogContext,
              ).textTheme.titleLarge?.copyWith(letterSpacing: 1.5),
            ),
            if (expiresAt.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '${s.t('Expires', 'समाप्ति')} · $expiresAt',
                style: TextStyle(
                  color: mutedColor(dialogContext),
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(SnackBar(content: Text(s.qrCopied)));
          },
          icon: const Icon(Icons.copy, size: 18),
          label: Text(s.copyCode),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(s.close),
        ),
      ],
    ),
  );
}
