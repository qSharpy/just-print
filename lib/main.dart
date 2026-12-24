import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxFlutterInitialize;

import 'data/store.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize();
  final support = await getApplicationSupportDirectory();
  final temp = Directory(p.join((await getTemporaryDirectory()).path, 'work'));
  // Left over from a print that was interrupted by closing the app.
  if (await temp.exists()) await temp.delete(recursive: true).catchError((_) => temp);
  await temp.create(recursive: true);
  runApp(JustPrintApp(store: await Store.load(support), temp: temp));
}
