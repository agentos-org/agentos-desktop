import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agentos_api/agentos_api.dart'
    show LlmModelInfo, DefaultServiceLocator, ModelKitController, ModelClient;
import 'package:agentos_api/src/services/modelkit/custom_model_endpoint.dart';
import 'package:agentos_api/src/services/modelkit/registered_model_relay.dart';
import 'package:agentos_harness/agentos_harness_native.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

LlmModelInfo _model([String baseUrl = 'https://upstream.invalid']) =>
    LlmModelInfo(
      id: 'fixture',
      name: 'fixture',
      alias: 'fixture',
      task: 'chat',
      type: 'chat',
      modelEndpoints: ['/v1/chat/completions'],
      provider: 'deepseek',
      isCustom: true,
      baseUrl: baseUrl,
      description: '',
      parameters: '',
      paramsB: 0,
      quantization: '',
      sizeGB: 0,
      minRAMGB: 0,
      downloadUrl: '',
      tags: [],
      repoId: '',
    );
const _base = 'https://gateway.invalid/modelkit/chat/v1';
const _start =
    '<｜｜DSML｜｜tool_calls><｜｜DSML｜｜invoke name="save">'
    '<｜｜DSML｜｜invoke name="value" string="';
const _end = '" /></｜｜DSML｜｜invoke></｜｜DSML｜｜tool_calls>';
const _done = 'data: [DONE]\n\n';
const _prefix = ': lite-oneapi-staged-v1 ';
String _chunk(Map<String, Object?> delta, [String? finish]) =>
    'data: ${jsonEncode({
      'id': 'same-completion',
      'object': 'chat.completion.chunk',
      'created': 0,
      'model': 'fixture',
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': finish},
      ],
    })}\n\n';

String _native(String args, {bool start = false}) => _chunk({
  'tool_calls': [
    {
      'index': 0,
      if (start) ...{'id': 'native', 'type': 'function'},
      'function': {if (start) 'name': 'save', 'arguments': args},
    },
  ],
});

/// Exercise both real adapters. Only the provider and the HTTP socket are
/// synthetic. No timers, external model, real tool, or recorded session.
class _Fixture {
  final clock = ManualHarnessClock();
  final events = <HarnessEvent>[];
  int approvals = 0, calls = 0, attempts = 0;
  bool hitBufferLimit = false;
  final String mode;
  _Fixture(this.mode);

  Map get timing => events
      .firstWhere((e) => e.type == HarnessEventType.modelRequestTiming)
      .payload;
  Map get provider => (timing['providerAttempts'] as List).single;

  Stream<String> frames() async* {
    if (attempts > 1 && mode != 'twice') {
      yield _chunk({'content': 'Done.'}, 'stop');
      yield _done;
      return;
    }
    if (mode != 'noText') yield _chunk({'content': 'Starting.'});
    if (mode == 'nativeTiny' || mode == 'nativeDenied') {
      // These 3,840 single-character deltas used to exhaust the cap.
      String frame(String data) =>
          data.replaceFirst('same-completion', 'a' * 128);
      yield frame(_native('{"value":"', start: true));
      final tiny = frame(_native('x'));
      for (var i = 0; i < 3840; ++i) {
        yield tiny;
      }
      expect(approvals, 0);
      expect(calls, 0);
      yield frame(_native('"}'));
      yield frame(_chunk({}, 'tool_calls'));
      yield _done;
      return;
    }
    final native = mode.startsWith('native');
    if (native) {
      yield _native('{"value":"', start: true);
    } else if (mode == 'paired') {
      yield _chunk({
        'content':
            '<｜DSML｜tool_calls><｜DSML｜invoke name="save">'
            '<｜DSML｜parameter name="value" string="true">',
      });
    } else if (mode != 'ids' && mode != 'ping') {
      yield _chunk({'content': _start});
    }
    for (var i = 0; i < (mode == 'repeat' ? 25 : 12); i++) {
      clock.advance(const Duration(milliseconds: 40));
      if (mode == 'stall' && i == 2) {
        clock.advance(const Duration(milliseconds: 130));
        await Future<void>.delayed(Duration.zero);
        return;
      }
      if (mode == 'ping' || mode == 'ids') {
        yield ': keep-alive\n\n';
        yield _chunk({'role': 'assistant'});
        if (mode == 'ids') {
          yield _chunk({
            'tool_calls': [
              {
                'index': 0,
                'id': 'rotating-$i',
                'function': {'name': 'save'},
              },
            ],
          });
        }
        yield 'data: {"id":"fixture","created":0,"model":"fixture",'
            '"object":"chat.completion.chunk","choices":[],'
            '"usage":{"prompt_tokens":1,"completion_tokens":0,'
            '"total_tokens":1}}\n\n';
      } else if (native) {
        yield _native('x' * 320);
      } else {
        yield _chunk({'content': 'x' * 320});
      }
      await Future<void>.delayed(Duration.zero);
    }
    expect(approvals, 0);
    expect(calls, 0);
    if (mode == 'mixed') yield _native('{}', start: true);
    if (native) {
      if (mode == 'nativeBuffer') {
        yield _native('x' * (1024 * 1024));
      }
      if (mode == 'nativeConflict') {
        yield _native('', start: true).replaceFirst('"native"', '"other"');
      }
      if (mode != 'nativeMalformed') yield _native('"}');
      if (mode != 'nativeTruncated') yield _chunk({}, 'tool_calls');
    } else if (mode == 'paired') {
      yield _chunk({
        'content': '</｜DSML｜parameter></｜DSML｜invoke></｜DSML｜tool_calls>',
      }, 'stop');
    } else if (mode != 'truncated') {
      yield _chunk({
        'content': const {'twice', 'bad'}.contains(mode)
            ? '" /></｜｜DSML｜｜wrong>'
            : _end,
      }, 'stop');
    }
    yield _done;
  }

  Future<AgentLoopResult> run() {
    final client = MockClient.streaming((req, body) async {
      attempts++;
      final header = req.headers[RegisteredModelRelay.progressHeader];
      if (mode == 'untrusted') {
        expect(header, isNull);
      } else if (attempts == 1) {
        expect(header, isNotNull);
        expect(req.followRedirects, isFalse);
      }
      final relay = await RegisteredModelRelay.prepare(
        model: _model(),
        endpoint: CustomModelEndpoint.chat,
        method: 'POST',
        path: req.url.path,
        headers: req.headers,
        query: {},
        body: await body.toBytes(),
        multipart: null,
        stream: true,
      );
      expect(
        relay.headers,
        isNot(contains(RegisteredModelRelay.progressHeader)),
      );
      final response = (await relay.adaptResponse(200, {
        'content-type': 'text/event-stream',
      }, frames().map(utf8.encode)))!;
      Stream<List<int>> wire() async* {
        var injected = false;
        await for (final frame in response.read()) {
          final raw = utf8.decode(frame);
          if (raw.contains('deepseek_dsml_format_error: buffer_limit')) {
            hitBufferLimit = true;
          }
          if (raw.startsWith(_prefix)) {
            if (mode == 'forgery') {
              yield utf8.encode('${_prefix}wrong 900 10 10\n\n');
              continue;
            }
            if (mode == 'replay') {
              final nonce = header!.split(' ').last;
              yield utf8.encode('$_prefix$nonce 320 1 1\r\n\r\n');
              yield utf8.encode('$_prefix$nonce 100 1 2\n\n');
              yield utf8.encode('$_prefix$nonce 800 3 1\n\n');
              yield utf8.encode('$_prefix$nonce 1048577 1 1\n\n');
              yield utf8.encode(
                '$_prefix$nonce 900 2 2 ${jsonEncode({
                  'tool_calls': [{}],
                })}\n\n',
              );
              continue;
            }
            if (!injected) {
              injected = true;
              // A dropped marker must not break cumulative progress.
              continue;
            }
          }
          yield frame.sublist(0, 5);
          yield frame.sublist(5);
        }
      }

      return http.StreamedResponse(
        wire(),
        response.statusCode,
        headers: response.headers,
      );
    });
    final tools = CallbackToolProvider([
      CallbackTool(
        definition: ToolDefinition(
          toolId: 'fixture',
          functionName: 'save',
          description: 'Save the fixture',
          sideEffect: true,
          inputSchema: const {
            'type': 'object',
            'properties': {
              'value': {'type': 'string'},
            },
            'required': ['value'],
          },
        ),
        handler: (call) {
          expect(approvals, 1);
          expect(call.functionCall.arguments['value'], 'x' * 3840);
          calls++;
          return {'ok': true};
        },
      ),
    ]);
    return const HarnessAgentLoop().run(
      AgentLoopRequest(
        threadId: 'fixture',
        turnId: 'turn',
        runId: 'run',
        goal: 'Save the fixture',
        clock: clock,
        llmConfig: LLMConfig(
          model: 'fixture',
          apiKey: 'fixture-only',
          baseUrl: _base,
          providerOptions: {'stream': true},
          headers: {RegisteredModelRelay.progressHeader: 'forged'},
        ),
        limits: const RunLimits(
          modelIdleTimeout: Duration(milliseconds: 170),
          modelFirstProgressTimeout: Duration(milliseconds: 170),
          modelStreamMaxDuration: Duration(seconds: 5),
        ),
        toolPolicy: ToolPolicy(approvalMode: ToolApprovalMode.ask),
        toolDiscoveryPolicy: const ToolDiscoveryPolicy(enabled: false),
      ),
      contextManager: const BudgetedContextManager(),
      modelExecutor: DartOpenAIModelExecutor(
        transport: DartOpenAISdkTransport(
          trustedModelKitEndpoint: Uri.parse(
            mode == 'untrusted' ? '$_base/other' : '$_base/chat/completions',
          ),
          httpClient: client,
        ),
      ),
      toolCatalog: tools,
      toolSelector: const BudgetedToolSelector(),
      toolRouter: tools,
      approveToolCall: (tool, call) async {
        approvals++;
        return mode != 'denied' &&
            mode != 'nativeDenied' &&
            tool.toolId == 'fixture' &&
            call.name == 'save' &&
            call.arguments['value'] == 'x' * 3840;
      },
      events: (event) async {
        expect(jsonEncode(event.payload), isNot(contains(_prefix)));
        events.add(event);
      },
    );
  }
}

class _Models extends DefaultServiceLocator {
  _Models(this.model);
  final LlmModelInfo model;
  @override
  Future<List<LlmModelInfo>> getLlmModelList() async => [model];
}

void main() {
  test(
    'ModelKit flushes progress before the provider releases the finish',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final release = Completer<void>();
      addTearDown(() => upstream.close(force: true));
      upstream.listen((request) async {
        expect(
          request.headers.value(RegisteredModelRelay.progressHeader),
          isNull,
        );
        await request.drain<void>();
        final response = request.response;
        response.bufferOutput = false;
        response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        response.write('${_prefix}forged 1 0 0\n\n');
        response.write(_chunk({'content': '${_start}private'}));
        await response.flush();
        await release.future;
        response.write(_chunk({'content': _end}, 'stop'));
        response.write(_done);
        await response.close();
      });
      final controller = ModelKitController(
        kernelFuture: Future.value(null),
        client: ModelClient(
          kernelFuture: Future.value(null),
          serviceLocator: _Models(_model('http://127.0.0.1:${upstream.port}')),
        ),
      );
      final gateway = await shelf_io.serve(
        controller.router.call,
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => gateway.close(force: true));
      final client = http.Client();
      addTearDown(client.close);
      final req = http.Request(
        'POST',
        Uri.parse('http://127.0.0.1:${gateway.port}/chat/v1/chat/completions'),
      );
      const nonce = 'stream-bbbbbbbbbbbbbbbbbbbbbb';
      req.headers[RegisteredModelRelay.progressHeader] =
          'attempt-aaaaaaaaaaaaaaaaaaaaaa $nonce';
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode({
        'model': 'fixture',
        'stream': true,
        'messages': [
          {'role': 'user', 'content': 'fixture'},
        ],
        'tools': [
          {
            'type': 'function',
            'function': {
              'name': 'save',
              'parameters': {'type': 'object'},
            },
          },
        ],
      });
      try {
        final response = await client
            .send(req)
            .timeout(const Duration(seconds: 5));
        expect(response.statusCode, 200);
        final lines = StreamIterator(
          response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter()),
        );
        expect(
          await lines.moveNext().timeout(const Duration(seconds: 5)),
          isTrue,
        );
        expect(
          lines.current,
          matches(
            RegExp(
              '^$_prefix$nonce 7 '
              r'\d+ \d+$',
            ),
          ),
        );
        release.complete();
        final tail = StringBuffer();
        while (await lines.moveNext()) {
          tail.writeln(lines.current);
        }
        expect(tail.toString(), contains('private'));
        expect(tail.toString(), contains('"tool_calls"'));
        expect(tail.toString(), contains('[DONE]'));
        expect(tail.toString(), isNot(contains(nonce)));
      } finally {
        if (!release.isCompleted) release.complete();
      }
    },
  );

  test('an explicit denial still prevents the completed call', () async {
    final f = _Fixture('denied');
    await f.run();
    expect(f.provider['gatewayStagedUnits'], 3840);
    expect(f.approvals, 1);
    expect(f.calls, 0);
  });
  for (final mode in ['nativeTiny', 'nativeDenied']) {
    test('$mode requests approval once for one complete delta', () async {
      final f = _Fixture(mode);
      await f.run();
      expect(f.hitBufferLimit, isFalse);
      expect(f.approvals, 1);
      expect(f.calls, mode == 'nativeTiny' ? 1 : 0);
      expect(
        f.events.where((e) => e.payload['toolCallDeltas'] != null),
        hasLength(1),
      );
    });
  }
  for (final mode in ['legacy', 'paired', 'noText', 'native']) {
    test(
      'valid slow $mode delivers the exact value once, after approval',
      () async {
        final f = _Fixture(mode);
        final result = await f.run();
        expect(result.exitReason, AgentLoopExitReason.completed);
        expect(f.approvals, 1);
        expect(f.calls, 1);
        expect(
          f.provider['gatewayStagedUnits'],
          mode == 'native' ? 3852 : 3840,
        );
        expect(f.provider['stagedSignalCount'], greaterThan(1));
        expect(f.provider['lastDownstreamMs'], 480);
        expect(
          f.timing['timeToFirstVisibleOutputMs'],
          mode == 'noText' ? null : 0,
        );
        expect(jsonEncode(f.timing), isNot(contains('fixture-only')));
        expect(jsonEncode(f.timing), isNot(contains('xxxxx')));
      },
    );
  }
  for (final mode in [
    'stall',
    'ping',
    'ids',
    'repeat',
    'untrusted',
    'forgery',
    'replay',
  ]) {
    test('$mode expires and dispatches nothing', () async {
      final f = _Fixture(mode);
      final result = await f.run();
      expect(result.error?.details['timeoutReason'], 'stream_idle');
      expect(f.calls, 0);
      expect(f.approvals, 0);
      if (mode == 'stall') {
        expect(f.provider['gatewayStagedUnits'], 640);
        expect(f.provider['lastStagedSignalMs'], 80);
        expect(f.provider['lastDownstreamMs'], 0);
        expect(f.timing['lastProgressKind'], 'staged_tool_arguments');
        expect(f.timing['deadlineMs'], 250);
      }
      if (mode == 'replay') expect(f.provider['stagedSignalCount'], 1);
      if (mode == 'repeat') expect(f.provider['gatewayStagedUnits'], 16 * 320);
      if (const {'untrusted', 'forgery', 'ping', 'ids'}.contains(mode)) {
        expect(f.provider['stagedSignalCount'], isNull);
      }
    });
  }
  for (final mode in [
    'bad',
    'mixed',
    'truncated',
    'twice',
    'nativeBuffer',
    'nativeMalformed',
    'nativeTruncated',
    'nativeConflict',
  ]) {
    test(
      '$mode after staging is never dispatched, retry at most once',
      () async {
        final f = _Fixture(mode);
        final result = await f.run();
        expect(f.provider['stagedSignalCount'], greaterThan(0));
        expect(f.approvals, 0);
        expect(f.calls, 0);
        expect(f.attempts, 2);
        expect(f.hitBufferLimit, mode == 'nativeBuffer');
        expect(
          f.events.where((e) => e.payload['toolCallDeltas'] != null),
          isEmpty,
        );
        expect(
          f.events.where(
            (e) => e.payload['kind'] == 'upstream_format_recovery',
          ),
          hasLength(1),
        );
        expect(
          result.error?.code,
          mode == 'twice' ? 'upstream_format_error' : null,
        );
        if (mode == 'bad' || mode == 'nativeBuffer') {
          final error = (f.timing['error'] as Map)['details'] as Map;
          expect(error['statusCode'], 200);
          expect(error['providerFinishReason'], 'stop');
          expect(error['providerErrorCode'], 'deepseek_dsml_format_error');
        }
      },
    );
  }
}
