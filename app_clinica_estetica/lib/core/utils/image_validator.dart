import 'dart:typed_data';

/// Erros de validação de upload de imagem.
class ImageValidationError implements Exception {
  final String message;
  ImageValidationError(this.message);
  @override
  String toString() => message;
}

/// Tamanho máximo permitido para upload (5 MB).
const int kMaxImageBytes = 5 * 1024 * 1024;

/// Valida bytes de imagem antes de subir para o storage.
///
/// Verifica:
/// - Tamanho ≤ 5 MB.
/// - Magic bytes correspondem a PNG, JPG ou WEBP.
///   (Não confiamos na extensão do arquivo — usuário pode renomear.)
///
/// Lança [ImageValidationError] se falhar.
void validateImageUpload(Uint8List bytes) {
  if (bytes.lengthInBytes > kMaxImageBytes) {
    final mb = (bytes.lengthInBytes / 1024 / 1024).toStringAsFixed(1);
    throw ImageValidationError(
      'Imagem muito grande ($mb MB). Limite: 5 MB.',
    );
  }
  if (!_isPng(bytes) && !_isJpg(bytes) && !_isWebp(bytes)) {
    throw ImageValidationError('Formato inválido. Use PNG, JPG ou WEBP.');
  }
}

bool _isPng(Uint8List b) =>
    b.length >= 8 &&
    b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 &&
    b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A;

bool _isJpg(Uint8List b) =>
    b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

/// WEBP: bytes 0-3 = "RIFF", bytes 8-11 = "WEBP".
bool _isWebp(Uint8List b) =>
    b.length >= 12 &&
    b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
    b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50;
