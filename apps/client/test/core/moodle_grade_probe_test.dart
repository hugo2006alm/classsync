import 'dart:io';
import 'package:classsync/core/integrations/moodle/moodle_grade_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'diagnostic permits credential read but blocks recovery writes',
    () async {
      final work = await Directory.systemTemp.createTemp(
        'readonly-probe-test.',
      );
      addTearDown(() => work.delete(recursive: true));
      final location = '${work.path}${Platform.pathSeparator}test.bin';
      final file = File(location);
      await file.writeAsBytes([1, 2, 3]);
      await readWindowsProbeCredential(() async {
        final protected = File(location);
        expect(protected.existsSync(), isTrue);
        expect(await protected.readAsBytes(), [1, 2, 3]);
        expect(() => protected.delete(), throwsUnsupportedError);
        expect(() => protected.writeAsBytes([9]), throwsUnsupportedError);
        expect(
          () => Directory('${work.path}/new').create(),
          throwsUnsupportedError,
        );
      });
      expect(await file.readAsBytes(), [1, 2, 3]);
    },
  );
}
