import 'dart:io';

import 'package:simulator/simulator.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runSimulatorCli(arguments);
}
