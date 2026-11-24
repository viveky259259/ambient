// Factory for the default ReviewLink implementation.
import '../link/review_link.dart';
import '../link/sample_link.dart';

typedef LinkFactory = ReviewLink Function();

/// Returns the default [ReviewLink] used when SAMPLE is not set.
ReviewLink createDefaultLink() {
  // TODO(link): RelayLink
  return SampleLink();
}

/// Default link factory wired into [main].
const LinkFactory defaultLinkFactory = createDefaultLink;
