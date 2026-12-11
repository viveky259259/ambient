// What the screens need from the connection to the Mac. lib/link/relay_link.dart implements it over the relay;
// lib/link/sample_link.dart implements it with the design's sample data, for tests and the design preview.
import 'package:flutter/foundation.dart';

import '../protocol/models.dart';

enum LinkStatus {
  /// No Mac paired on this device yet.
  unpaired,

  /// Paired; opening the socket or waiting for the Mac's first state.
  connecting,

  /// The Mac's state is current.
  online,

  /// The relay is reachable but the Mac hasn't sent anything for over 90 s, or the socket is down.
  offline,
}

/// What became of a request: still waiting, done, or refused with a reason to show.
class Outcome {
  const Outcome.pending()
    : ok = null,
      message = null,
      image = null,
      text = null,
      lines = null;
  const Outcome.done([this.message, this.image, this.text, this.lines])
    : ok = true;
  const Outcome.failed(this.message)
    : ok = false,
      image = null,
      text = null,
      lines = null;

  final bool? ok;
  final String? message;

  /// What a screenshot brought back: a picture of the chat, or its terminal text.
  final Uint8List? image;
  final String? text;

  /// What a chat request brought back: its latest messages, oldest first.
  final List<ChatLine>? lines;

  bool get isPending => ok == null;
}

abstract class ReviewLink extends ChangeNotifier {
  LinkStatus get status;

  /// The Mac's latest state; [MacState.empty] before the first one.
  MacState get state;

  /// When the last state arrived.
  DateTime? get lastSeen;

  /// The paired Mac's name, if any.
  String? get macName;

  /// Pairs with the Mac in [link] (the text of the QR code). Completes with an error message, or null on success.
  Future<String?> pair(String link);

  /// Forgets the Mac on this device.
  Future<void> unpair();

  /// Each returns a listenable outcome that settles when the Mac answers (or after 15 s with a failure).
  ValueListenable<Outcome> answer(Ask ask, {required bool allow});
  ValueListenable<Outcome> markReviewed(Review review);
  ValueListenable<Outcome> sendBack(Review review, String text);

  /// Types [text] into [session]'s chat on the Mac, as if the user had.
  ValueListenable<Outcome> message(AgentSession session, String text) =>
      ValueNotifier(const Outcome.failed("This Mac can't take messages yet."));

  /// Asks the Mac for a look at [session]'s chat: a picture of its window, or its terminal text.
  ValueListenable<Outcome> screenshot(AgentSession session) =>
      ValueNotifier(const Outcome.failed("This Mac can't show chats yet."));

  /// Asks the Mac for [session]'s latest messages, read from its agent's transcript.
  ValueListenable<Outcome> chat(AgentSession session) => ValueNotifier(
    const Outcome.failed("This Mac can't show chat messages yet."),
  );

  void refresh();
}
