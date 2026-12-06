import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'share_intake.dart';

/// The receipt that was just shared and is waiting on the confirmation screen.
/// Held in a provider (not in go_router's `extra`) so it survives cold starts.
class PendingReceiptNotifier extends Notifier<SharedReceipt?> {
  @override
  SharedReceipt? build() => null;

  void set(SharedReceipt receipt) => state = receipt;

  void clear() => state = null;
}

final pendingReceiptProvider =
    NotifierProvider<PendingReceiptNotifier, SharedReceipt?>(
      PendingReceiptNotifier.new,
    );
