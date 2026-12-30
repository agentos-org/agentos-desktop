import 'dart:convert';

import 'package:agentos_api/agentos_api.dart' show CustomModelEndpoint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import '../../../services/system/notification_service.dart';
import '../controllers/model_manager_controller.dart';
import '../models/model_info.dart';
import 'model_task_chip.dart';

/// API documentation detail page
class ApiDocsView extends StatelessWidget {
  final ModelInfo model;
  
  const ApiDocsView({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<ModelManagerController>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pathPrefix = _getProxyPathPrefix(model.type);
    final baseUrl = ApiConfig.getServiceUrl(pathPrefix, GatewayHost.instance.currentPort);
    final titleColor = isDark ? Colors.white : null;
    final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final backBtnBg = isDark ? Colors.white12 : Colors.grey.shade100;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => controller.closeApiDocs(),
                icon: Icon(Icons.arrow_back_rounded, color: isDark ? Colors.white70 : null),
                tooltip: 'back'.tr,
                style: IconButton.styleFrom(
                  backgroundColor: backBtnBg,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          model.displayName,
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: titleColor),
                        ),
                        const SizedBox(width: 12),
                        ModelTaskChip(task: model.type),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        'apiDocs'.tr,
                        if (model.parameters.isNotEmpty) model.parameters,
                        if (model.quantization.isNotEmpty) model.quantization,
                      ].join(' · '),
                      style: TextStyle(fontSize: 14, color: subtitleColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          _buildApiBaseInfoCard(context, baseUrl, model),
          const SizedBox(height: 20),
          if (model.type != ModelTask.realtime) ...[
            _buildApiEndpointsCard(context, model.type, baseUrl, model.alias),
            const SizedBox(height: 20),
          ],
          _buildApiExamplesCard(context, model.type, baseUrl, model.alias, pathPrefix),
          const SizedBox(height: 20),
          _buildApiTipsCard(context, model.type),
        ],
      ),
    );
  }
  
  /// API basic information card
  Widget _buildApiBaseInfoCard(BuildContext context, String baseUrl, ModelInfo model) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : null;
    final infoBoxBg = isDark ? const Color(0xFF667eea).withValues(alpha: 0.2) : const Color(0xFF667eea).withValues(alpha: 0.08);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.link_rounded, size: 20, color: Color(0xFF667eea)),
              const SizedBox(width: 10),
              Text(
                'apiBaseInfo'.tr,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (model.type == ModelTask.realtime) ...[
            _buildInfoRowWithCopy(context, 'WebSocket URL', _realtimeUrl(baseUrl)),
            _buildInfoRowWithCopy(context, 'Model ID', model.id),
          ] else ...[
            _buildInfoRowWithCopy(context, 'Base URL', baseUrl),
            _buildInfoRowWithCopy(context, 'Model Alias', model.alias),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: infoBoxBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline, size: 18, color: Color(0xFF667eea)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    model.type == ModelTask.realtime
                        ? CustomModelEndpoint.realtime.label
                        : 'apiOpenaiCompatible'.tr,
                    style: const TextStyle(fontSize: 13, color: Color(0xFF667eea)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _realtimeUrl(String baseUrl) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: '${base.path}${CustomModelEndpoint.realtime.path}',
      queryParameters: {'model': model.id},
    ).toString();
  }

  /// Info row with a copy button
  Widget _buildInfoRowWithCopy(BuildContext context, String label, String value) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final labelColor = isDark ? Colors.white70 : Colors.grey.shade600;
    final valueBg = isDark ? const Color(0xFF1C1C1E) : Colors.grey.shade50;
    final valueColor = isDark ? Colors.white : null;
    final copyIconColor = isDark ? Colors.white54 : Colors.grey.shade500;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: labelColor),
            ),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: valueBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      value,
                      style: TextStyle(
                        fontSize: 13,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w500,
                        color: valueColor,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: value));
                      NotificationService.instance.success('copied'.tr, 'labelCopiedToClipboard'.trParams({'label': label}));
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.copy, size: 16, color: copyIconColor),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
  
  /// API endpoint card (shows different endpoints by model type)
  Widget _buildApiEndpointsCard(BuildContext context, ModelTask type, String baseUrl, String modelAlias) {
    final endpoints = _getEndpointsForType(type);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : null;
    final sectionColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.api_rounded, size: 20, color: Color(0xFF667eea)),
              const SizedBox(width: 10),
              Text(
                'apiEndpointsFor'.trParams({'type': type.localizedDisplayName}),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...endpoints.map((e) => _buildEndpointRow(context, e['method']!, e['path']!, e['desc']!)),
          Divider(height: 24, color: isDark ? Colors.white12 : null),
          Text(
            'commonEndpoints'.tr,
            style: TextStyle(fontSize: 13, color: sectionColor, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 8),
          _buildEndpointRow(context, 'GET', '/health', 'healthCheck'.tr),
        ],
      ),
    );
  }
  
  /// Get the API endpoints of the given type
  List<Map<String, String>> _getEndpointsForType(ModelTask type) {
    switch (type) {
      case ModelTask.realtime:
        return [
          {'method': 'GET', 'path': CustomModelEndpoint.realtime.path, 'desc': 'OpenAI Realtime WebSocket'},
        ];
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        throw UnsupportedError('${type.name} has no local inference endpoint');
      case ModelTask.chat:
        // Besides Chat Completions, the gateway relays Anthropic Messages and
        // OpenAI Responses to the local llama-server, which serves both.
        if (model.hasVision) {
          return [
            {'method': 'POST', 'path': '/v1/chat/completions', 'desc': 'endpointVisionChat'.tr},
            {'method': 'POST', 'path': '/v1/messages', 'desc': 'endpointMessages'.tr},
            {'method': 'POST', 'path': '/v1/responses', 'desc': 'endpointResponses'.tr},
          ];
        }
        return [
          {'method': 'POST', 'path': '/v1/chat/completions', 'desc': 'endpointChatCompletions'.tr},
          {'method': 'POST', 'path': '/v1/completions', 'desc': 'endpointTextCompletions'.tr},
          {'method': 'POST', 'path': '/v1/messages', 'desc': 'endpointMessages'.tr},
          {'method': 'POST', 'path': '/v1/responses', 'desc': 'endpointResponses'.tr},
        ];
      case ModelTask.embedding:
        if (model.needsMmproj) {
          return [
            {'method': 'POST', 'path': '/v1/embeddings', 'desc': 'endpointMultimodalEmbeddings'.tr},
          ];
        }
        return [
          {'method': 'POST', 'path': '/v1/embeddings', 'desc': 'endpointTextEmbeddings'.tr},
        ];
      case ModelTask.tts:
        return [
          {'method': 'POST', 'path': '/v1/audio/speech', 'desc': 'endpointTts'.tr},
          {'method': 'GET', 'path': '/v1/audio/voices', 'desc': 'endpointTtsVoices'.tr},
        ];
      case ModelTask.asr:
        return [
          {'method': 'POST', 'path': '/v1/audio/transcriptions', 'desc': 'endpointStt'.tr},
        ];
      case ModelTask.decision:
        return [
          {'method': 'POST', 'path': '/v1/systemone', 'desc': 'endpointSystemOne'.tr},
        ];
    }
  }
  
  /// Endpoint row
  Widget _buildEndpointRow(BuildContext context, String method, String path, String desc) {
    final isGet = method == 'GET';
    final methodColor = isGet ? const Color(0xFF34C759) : const Color(0xFF007AFF);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rowBg = isDark ? const Color(0xFF1C1C1E) : Colors.grey.shade50;
    final pathColor = isDark ? Colors.white : null;
    final descColor = isDark ? Colors.white70 : Colors.grey.shade600;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: rowBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: methodColor,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              method,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            path,
            style: TextStyle(
              fontSize: 13,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w500,
              color: pathColor,
            ),
          ),
          const Spacer(),
          Text(
            desc,
            style: TextStyle(fontSize: 12, color: descColor),
          ),
        ],
      ),
    );
  }
  
  /// API example code card
  Widget _buildApiExamplesCard(BuildContext context, ModelTask type, String baseUrl, String modelAlias, String pathPrefix) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final titleColor = isDark ? Colors.white : null;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: isDark ? Colors.black.withValues(alpha: 0.3) : Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.code_rounded, size: 20, color: Color(0xFF667eea)),
              const SizedBox(width: 10),
              Text(
                'exampleCode'.tr,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: titleColor),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (type == ModelTask.realtime)
            _buildCodeBlock(context, 'JavaScript', '''
const socket = new WebSocket(${jsonEncode(_realtimeUrl(baseUrl))});

socket.addEventListener("message", ({ data }) => {
  const event = JSON.parse(data);
  if (event.type === "session.created") {
    socket.send(JSON.stringify({
      type: "session.update",
      session: { type: "realtime", output_modalities: ["audio"] }
    }));
  }
  console.log(event);
});
''')
          else ...[
            _buildCodeBlock(context, 'curl', _getCurlExample(type, baseUrl, modelAlias)),
            const SizedBox(height: 16),
            _buildCodeBlock(context, 'Python', _getPythonExample(type, pathPrefix, modelAlias)),
          ],
        ],
      ),
    );
  }
  
  /// Get the curl example
  String _getCurlExample(ModelTask type, String baseUrl, String modelAlias) {
    final hello = 'exHello'.tr;
    final textToVec = 'exTextToVectorize'.tr;
    final imgDesc = 'exImageDescription'.tr;
    final descImg = 'exDescribeImage'.tr;
    final testSpeech = 'exTestSpeech'.tr;
    final cTextVec = 'exCommentTextVectorize'.tr;
    final cImgVec = 'exCommentImageVectorize'.tr;
    final cChatCompletions = 'exCommentChatCompletions'.tr;
    final cMessages = 'exCommentAnthropicMessages'.tr;
    final cResponses = 'exCommentResponsesApi'.tr;

    switch (type) {
      case ModelTask.realtime:
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        throw UnsupportedError('${type.name} has no local inference endpoint');
      case ModelTask.chat:
        if (model.hasVision) {
          return '''$cChatCompletions
curl $baseUrl/v1/chat/completions \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "messages": [{
      "role": "user",
      "content": [
        {"type": "text", "text": "$descImg"},
        {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,..."}}
      ]
    }]
  }'

$cMessages
curl $baseUrl/v1/messages \\
  -H "Content-Type: application/json" \\
  -H "anthropic-version: 2023-06-01" \\
  -d '{
    "model": "$modelAlias",
    "max_tokens": 1024,
    "messages": [{
      "role": "user",
      "content": [
        {"type": "text", "text": "$descImg"},
        {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": "..."}}
      ]
    }]
  }'

$cResponses
curl $baseUrl/v1/responses \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": [{
      "role": "user",
      "content": [
        {"type": "input_text", "text": "$descImg"},
        {"type": "input_image", "image_url": "data:image/jpeg;base64,..."}
      ]
    }]
  }' ''';
        }
        return '''$cChatCompletions
curl $baseUrl/v1/chat/completions \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "messages": [{"role": "user", "content": "$hello"}],
    "stream": true
  }'

$cMessages
curl $baseUrl/v1/messages \\
  -H "Content-Type: application/json" \\
  -H "anthropic-version: 2023-06-01" \\
  -d '{
    "model": "$modelAlias",
    "max_tokens": 1024,
    "messages": [{"role": "user", "content": "$hello"}]
  }'

$cResponses
curl $baseUrl/v1/responses \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": "$hello"
  }' ''';
      case ModelTask.embedding:
        if (model.needsMmproj) {
          return '''$cTextVec
curl $baseUrl/v1/embeddings \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": "$textToVec"
  }'

$cImgVec
curl $baseUrl/v1/embeddings \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": [
      {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,..."}},
      {"type": "text", "text": "$imgDesc"}
    ]
  }' ''';
        }
        return '''curl $baseUrl/v1/embeddings \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": "$textToVec"
  }' ''';
      case ModelTask.tts:
        final cQueryVoices = 'exCommentQueryVoices'.tr;
        final cTts = 'exCommentTts'.tr;
        return '''$cQueryVoices
curl -s $baseUrl/v1/audio/voices

$cTts
curl $baseUrl/v1/audio/speech \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "input": "$testSpeech",
    "voice": "default"
  }' --output speech.wav''';
      case ModelTask.asr:
        return '''curl $baseUrl/v1/audio/transcriptions \\
  -F "file=@audio.mp3" \\
  -F "model=$modelAlias"''';
      case ModelTask.decision:
        final cAsk = 'exCommentDecisionAsk'.tr;
        final dState = 'exDecisionState'.tr;
        final dRoute = 'exDecisionRouteQ'.tr;
        final dBilling = 'exDecisionBilling'.tr;
        final dShipping = 'exDecisionShipping'.tr;
        final dTechnical = 'exDecisionTechnical'.tr;
        final dAngry = 'exDecisionAngryQ'.tr;
        final dUrgency = 'exDecisionUrgencyQ'.tr;
        final dLevel0 = 'exDecisionLevel0'.tr;
        final dLevel1 = 'exDecisionLevel1'.tr;
        final dLevel2 = 'exDecisionLevel2'.tr;
        final dLevel3 = 'exDecisionLevel3'.tr;
        return '''$cAsk
curl $baseUrl/v1/systemone \\
  -H "Content-Type: application/json" \\
  -d '{
    "model": "$modelAlias",
    "state": "$dState",
    "questions": {
      "route": {
        "type": "choice",
        "instructions": "$dRoute",
        "criteria": {
          "billing": "$dBilling",
          "shipping": "$dShipping",
          "technical": "$dTechnical"
        }
      },
      "angry": {"type": "noul", "instructions": "$dAngry"},
      "urgency": {
        "type": "score",
        "instructions": "$dUrgency",
        "criteria": ["$dLevel0", "$dLevel1", "$dLevel2", "$dLevel3"]
      }
    }
  }' ''';
    }
  }
  
  /// Get the Python example
  String _getPythonExample(ModelTask type, String pathPrefix, String modelAlias) {
    final serviceUrl = ApiConfig.getServiceUrl(pathPrefix);
    final cLocalNoKey = 'exCommentLocalNoKey'.tr;
    final hello = 'exHello'.tr;
    final textToVec = 'exTextToVectorize'.tr;
    final imgDescText = 'exCommentImageDescText'.tr;
    final descImg = 'exDescribeImage'.tr;
    final testSpeech = 'exTestSpeech'.tr;
    final cStreamChat = 'exCommentStreamChat'.tr;
    final cTextVec = 'exCommentTextVectorize'.tr;
    final cImgVecHttp = 'exCommentImageVectorizeHttp'.tr;
    final cReadEncode = 'exCommentReadAndEncode'.tr;
    final cImgChat = 'exCommentImageChat'.tr;
    final cTts = 'exCommentTts'.tr;
    final cSaveAudio = 'exCommentSaveAudio'.tr;
    final cStt = 'exCommentStt'.tr;
    final cAnthropicSdk = 'exCommentAnthropicSdk'.tr;
    final cResponses = 'exCommentResponsesApi'.tr;
    final vecDim = 'exVectorDim'.tr;
    final imgVecDim = 'exImageVectorDim'.tr;

    final baseSetup = '''from openai import OpenAI

client = OpenAI(
    base_url="$serviceUrl/v1",
    api_key="not-needed"  $cLocalNoKey
)
''';

    switch (type) {
      case ModelTask.realtime:
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        throw UnsupportedError('${type.name} has no local inference endpoint');
      case ModelTask.chat:
        if (model.hasVision) {
          return '''$baseSetup
import base64

$cReadEncode
with open("image.jpg", "rb") as f:
    image_data = base64.b64encode(f.read()).decode()

$cImgChat
response = client.chat.completions.create(
    model="$modelAlias",
    messages=[{
        "role": "user",
        "content": [
            {"type": "text", "text": "$descImg"},
            {"type": "image_url", "image_url": {
                "url": f"data:image/jpeg;base64,{image_data}"
            }}
        ]
    }]
)

print(response.choices[0].message.content)

$cAnthropicSdk
from anthropic import Anthropic

anthropic_client = Anthropic(
    base_url="$serviceUrl",
    api_key="not-needed"  $cLocalNoKey
)

message = anthropic_client.messages.create(
    model="$modelAlias",
    max_tokens=1024,
    messages=[{
        "role": "user",
        "content": [
            {"type": "text", "text": "$descImg"},
            {"type": "image", "source": {
                "type": "base64",
                "media_type": "image/jpeg",
                "data": image_data
            }}
        ]
    }]
)

print(message.content[0].text)

$cResponses
response = client.responses.create(
    model="$modelAlias",
    input=[{
        "role": "user",
        "content": [
            {"type": "input_text", "text": "$descImg"},
            {"type": "input_image", "image_url": f"data:image/jpeg;base64,{image_data}"}
        ]
    }]
)

print(response.output_text)''';
        }
        return '''$baseSetup
$cStreamChat
response = client.chat.completions.create(
    model="$modelAlias",
    messages=[{"role": "user", "content": "$hello"}],
    stream=True
)

for chunk in response:
    if chunk.choices[0].delta.content:
        print(chunk.choices[0].delta.content, end="")

$cAnthropicSdk
from anthropic import Anthropic

anthropic_client = Anthropic(
    base_url="$serviceUrl",
    api_key="not-needed"  $cLocalNoKey
)

message = anthropic_client.messages.create(
    model="$modelAlias",
    max_tokens=1024,
    messages=[{"role": "user", "content": "$hello"}]
)

print(message.content[0].text)

$cResponses
response = client.responses.create(
    model="$modelAlias",
    input="$hello"
)

print(response.output_text)''';
      case ModelTask.embedding:
        if (model.needsMmproj) {
          return '''$baseSetup
import base64, requests

$cTextVec
response = client.embeddings.create(
    model="$modelAlias",
    input="$textToVec"
)
embedding = response.data[0].embedding
print(f"$vecDim: {len(embedding)}")

$cImgVecHttp
with open("image.jpg", "rb") as f:
    image_data = base64.b64encode(f.read()).decode()

resp = requests.post(
    "$serviceUrl/v1/embeddings",
    json={
        "model": "$modelAlias",
        "input": [
            {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{image_data}"}},
            {"type": "text", "text": "$imgDescText"}
        ]
    }
)
print(f"$imgVecDim: {len(resp.json()['data'][0]['embedding'])}")''';
        }
        return '''$baseSetup
$cTextVec
response = client.embeddings.create(
    model="$modelAlias",
    input="$textToVec"
)

embedding = response.data[0].embedding
print(f"$vecDim: {len(embedding)}")''';
      case ModelTask.tts:
        final cQueryVoices = 'exCommentQueryVoices'.tr;
        return '''$baseSetup
import requests

$cQueryVoices
voices_resp = requests.get("$serviceUrl/v1/audio/voices")
print(voices_resp.json())

$cTts
response = client.audio.speech.create(
    model="$modelAlias",
    input="$testSpeech",
    voice="default"
)

$cSaveAudio
response.stream_to_file("speech.wav")''';
      case ModelTask.asr:
        return '''$baseSetup
$cStt
with open("audio.mp3", "rb") as audio_file:
    response = client.audio.transcriptions.create(
        model="$modelAlias",
        file=audio_file
    )

print(response.text)''';
      case ModelTask.decision:
        // The decision endpoint is not a standard OpenAI interface, so it is called directly with requests
        final cAsk = 'exCommentDecisionAsk'.tr;
        final cChoice = 'exCommentDecisionChoice'.tr;
        final cNoul = 'exCommentDecisionNoul'.tr;
        final cScore = 'exCommentDecisionScore'.tr;
        final dState = 'exDecisionState'.tr;
        final dRoute = 'exDecisionRouteQ'.tr;
        final dBilling = 'exDecisionBilling'.tr;
        final dShipping = 'exDecisionShipping'.tr;
        final dTechnical = 'exDecisionTechnical'.tr;
        final dAngry = 'exDecisionAngryQ'.tr;
        final dUrgency = 'exDecisionUrgencyQ'.tr;
        final dLevel0 = 'exDecisionLevel0'.tr;
        final dLevel1 = 'exDecisionLevel1'.tr;
        final dLevel2 = 'exDecisionLevel2'.tr;
        final dLevel3 = 'exDecisionLevel3'.tr;
        return '''import requests

$cAsk
resp = requests.post(
    "$serviceUrl/v1/systemone",
    json={
        "model": "$modelAlias",
        "state": "$dState",
        "questions": {
            "route": {
                "type": "choice",
                "instructions": "$dRoute",
                "criteria": {
                    "billing": "$dBilling",
                    "shipping": "$dShipping",
                    "technical": "$dTechnical",
                },
            },
            "angry": {"type": "noul", "instructions": "$dAngry"},
            "urgency": {
                "type": "score",
                "instructions": "$dUrgency",
                "criteria": ["$dLevel0", "$dLevel1", "$dLevel2", "$dLevel3"],
            },
        },
    },
)
answers = resp.json()["answers"]

$cChoice
print(answers["route"]["choice"], answers["route"]["confidence"])

$cNoul
print(answers["angry"]["noul"])

$cScore
print(answers["urgency"]["score"])''';
    }
  }
  
  /// Code block (light mode keeps the original dark code block style, dark mode adjusts the contrast slightly)
  Widget _buildCodeBlock(BuildContext context, String language, String code) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C1E) : const Color(0xFF1a1a2e);
    final barBg = isDark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.05);
    final labelColor = isDark ? Colors.white70 : Colors.white70;
    final copyBg = isDark ? Colors.white.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.1);
    final copyColor = isDark ? Colors.white70 : Colors.white.withValues(alpha: 0.7);
    final codeColor = isDark ? Colors.green.shade300 : Colors.green.shade400;

    return Container(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: barBg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
            ),
            child: Row(
              children: [
                Text(
                  language,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: labelColor,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: code));
                    NotificationService.instance.success('copied'.tr, 'codeCopied'.trParams({'language': language}));
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: copyBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy, size: 14, color: copyColor),
                        const SizedBox(width: 4),
                        Text(
                          'copy'.tr,
                          style: TextStyle(fontSize: 12, color: copyColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              code,
              style: TextStyle(
                fontSize: 12,
                fontFamily: 'monospace',
                color: codeColor,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
  
  /// API hint card
  Widget _buildApiTipsCard(BuildContext context, ModelTask type) {
    final tips = _getTipsForType(type);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF667eea).withValues(alpha: 0.18) : const Color(0xFF667eea).withValues(alpha: 0.08);
    final borderColor = isDark ? const Color(0xFF667eea).withValues(alpha: 0.35) : const Color(0xFF667eea).withValues(alpha: 0.2);
    final tipTextColor = isDark ? Colors.white70 : Colors.grey.shade700;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.lightbulb_outline, size: 20, color: Color(0xFF667eea)),
              const SizedBox(width: 10),
              Text(
                'usageTips'.tr,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF667eea),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...tips.map((tip) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('•', style: TextStyle(color: Color(0xFF667eea), fontSize: 14)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tip,
                    style: TextStyle(fontSize: 13, color: tipTextColor, height: 1.4),
                  ),
                ),
              ],
            ),
          )),
        ],
      ),
    );
  }
  
  /// Get the usage hints of the given type
  List<String> _getTipsForType(ModelTask type) {
    switch (type) {
      case ModelTask.realtime:
        return ['modelRealtimeApiTip'.tr];
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        throw UnsupportedError('${type.name} has no local inference endpoint');
      case ModelTask.chat:
        if (model.hasVision) {
          return [
            'tipVisionBase64'.tr,
            'tipVisionMultiImage'.tr,
            'tipVisionResolution'.tr,
            'tipChatProtocols'.tr,
            'tipChatAnthropicBaseUrl'.tr,
          ];
        }
        return [
          'tipTextGenChat'.tr,
          'tipTextGenStream'.tr,
          'tipTextGenTemperature'.tr,
          'tipTextGenNoApiKey'.tr,
          'tipChatProtocols'.tr,
          'tipChatAnthropicBaseUrl'.tr,
        ];
      case ModelTask.embedding:
        if (model.needsMmproj) {
          return [
            'tipEmbeddingMultimodal'.tr,
            'tipEmbeddingCrossModal'.tr,
            'tipEmbeddingImageBase64'.tr,
            'tipEmbeddingBatchMixed'.tr,
            'tipEmbeddingNormalized'.tr,
          ];
        }
        return [
          'tipEmbeddingText'.tr,
          'tipEmbeddingBatch'.tr,
          'tipEmbeddingNormalized'.tr,
        ];
      case ModelTask.tts:
        return [
          'tipTtsVoice'.tr,
          'tipTtsFormat'.tr,
          'tipTtsChunk'.tr,
        ];
      case ModelTask.asr:
        return [
          'tipSttFormats'.tr,
          'tipSttSizeLimit'.tr,
          'tipSttLanguage'.tr,
        ];
      case ModelTask.decision:
        return [
          'tipDecisionOnlyEndpoint'.tr,
          'tipDecisionQuestions'.tr,
          'tipDecisionCriteria'.tr,
          'tipDecisionConfidence'.tr,
          'tipDecisionLongInput'.tr,
          if (model.hasVision) 'tipDecisionVision'.tr,
        ];
    }
  }

  /// Get the unified proxy path prefix corresponding to the model task
  String _getProxyPathPrefix(ModelTask type) {
    switch (type) {
      case ModelTask.realtime:
        return ApiConfig.modelRealtimePath;
      case ModelTask.image:
      case ModelTask.video:
      case ModelTask.music:
        throw UnsupportedError('${type.name} has no local inference endpoint');
      case ModelTask.chat:
        return ApiConfig.modelChatPath;
      case ModelTask.embedding:
        return ApiConfig.modelEmbeddingPath;
      case ModelTask.tts:
        return ApiConfig.modelTtsPath;
      case ModelTask.asr:
        return ApiConfig.modelAsrPath;
      case ModelTask.decision:
        return ApiConfig.modelDecisionPath;
    }
  }
}
