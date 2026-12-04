import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/services/hermes_gateway_service.dart';
import 'package:hermes_mobile/ui/settings/model_picker_sheet.dart';

class _CatalogGateway extends HermesGatewayService {
  _CatalogGateway() : super(serverUrl: 'http://localhost', token: '');

  final requests = <bool>[];

  @override
  Future<Map<String, dynamic>> getModelOptions({bool refresh = false}) async {
    requests.add(refresh);
    return {
      'providers': [
        {
          'slug': 'example',
          'models': [
            ...List.generate(40, (index) => 'model-$index'),
            if (refresh) {'id': 'model-new', 'name': 'New release'},
          ],
        },
      ],
    };
  }
}

void main() {
  testWidgets('refresh reveals a model beyond the original 40 entries',
      (tester) async {
    final gateway = _CatalogGateway();
    addTearDown(gateway.dispose);
    ModelOption? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await ModelPickerSheet.show(
                context,
                gateway: gateway,
                currentModel: 'example/model-0',
              );
            },
            child: const Text('Open picker'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'model-new');
    await tester.pumpAndSettle();
    expect(find.text('New release'), findsNothing);

    await tester.tap(find.byTooltip('刷新模型列表'));
    await tester.pumpAndSettle();
    expect(gateway.requests, [false, true]);
    await tester.tap(find.text('New release'));
    await tester.pumpAndSettle();
    expect(selected?.provider, 'example');
    expect(selected?.id, 'model-new');
  });
}
