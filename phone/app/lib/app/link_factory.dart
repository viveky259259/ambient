// Which ReviewLink the app runs on: the relay, or the design's sample data with --dart-define=SAMPLE=true.
import '../link/relay_link.dart';
import '../link/review_link.dart';

typedef LinkFactory = ReviewLink Function();

/// The link to the paired Mac, over the relay; unpaired until the user scans or pastes a code.
ReviewLink createDefaultLink() {
  return RelayLink();
}

/// Default link factory wired into [main].
const LinkFactory defaultLinkFactory = createDefaultLink;
