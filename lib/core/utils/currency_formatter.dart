// lib/core/utils/currency_formatter.dart
// Currency formatter: converts amounts to FCFA format.

class CurrencyFormatter {
  CurrencyFormatter._();

  // Format as "14 250.00 FCFA" or "142.50 FCFA"
  static String formatFCFA(num amount) {
    // Use space as thousands separator, 2 decimal places
    final String formatted = amount.toStringAsFixed(2);
    final parts = formatted.split('.');
    final String whole = parts[0];
    final String decimals = parts[1];

    // Add spaces for thousands
    final buffer = StringBuffer();
    int count = 0;
    for (int i = whole.length - 1; i >= 0; i--) {
      if (count == 3 && i != 0) {
        buffer.write(' ');
        count = 0;
      }
      buffer.write(whole[i]);
      count++;
    }
    final String spaced = buffer.toString().split('').reversed.join('');

    return '$spaced.$decimals FCFA';
  }

  // Compact format for small spaces
  static String formatCompact(num amount) {
    return '${amount.toStringAsFixed(2)} FCFA';
  }
}