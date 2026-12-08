// Entry point for Ambient Review (phone and web).
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/launch_code.dart';
import 'app/link_factory.dart';
import 'link/sample_link.dart';

void main() {
  const useSample = bool.fromEnvironment('SAMPLE');
  final link = useSample ? SampleLink() : defaultLinkFactory();
  runApp(AmbientReviewApp(link: link, pairCode: takeLaunchPairCode()));
}
