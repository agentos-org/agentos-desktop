# Buffered DeepSeek tool streams

This fixture runs the ModelKit registered relay, DeepSeek adapter, Dart OpenAI
SDK and Harness loop together. A loopback HTTP test withholds the upstream
finish until the progress comment reaches the downstream client. The other
tests use a synthetic HTTP client and a manual clock. The only tool compares
a synthetic string in memory. No test contacts a model or opens a user session.

## Run locally

Use the Desktop submodules in `packages/`. The fixture resolves the published
Lite OneAPI dependency through `agentos_api` (0.4.4 or a compatible update).

```sh
cd tool/stream_progress
dart pub get
dart test
```

When testing an unpublished adapter, place a local `dependency_overrides`
entry in this fixture's `pubspec_overrides.yaml`. Remove the override and run
`dart pub get` again before checking the published release.

## Trace an idle timeout

Match the Harness `model.request_timing.attemptId` with the Gateway's
`DeepSeek stream attempt` summary. These measurements contain elapsed
milliseconds, counts and a correlation ID. The progress path never logs the
request nonce, credentials, argument strings or their hashes.

| Observation | Clock and meaning |
| --- | --- |
| Gateway `lastUpstreamMs` | Time of the last content, reasoning or recognized argument delta, relative to adapter subscription |
| Gateway `lastStagedMs` and `stagedUnits` | Last admitted parameter fragment and cumulative nonblank fragment length in UTF-16 units |
| Harness `providerAttempts[].gatewayLastUpstreamMs` and `gatewayLastStagedMs` | Gateway offsets from the most recent accepted staged signal |
| Harness `lastStagedSignalMs` and `lastDownstreamMs` in that same attempt | Local receive times for the signal and actual model content relative to the Harness call |

Compare gaps on the same clock. A recent staged signal with old downstream
content indicates active buffering. If the Gateway's final counters exceed
those delivered to Harness, check signal delivery and `suppressedRepeats`.
When both Gateway observations stop advancing, no further useful upstream
data reached the adapter. A missing Gateway summary or a missing signal alone
cannot establish a provider stall.

For `deepseek_dsml_format_error`, check the Gateway's format category.
Native arguments are appended in arrival order per choice and tool index.
The shared 1,048,576-unit budget charges each retained envelope and call
identity once, plus escaped argument text, deferred finishes and usage.
`bufferedUnits` reports this accounting, and `nativeCalls` counts retained
native calls. Neither is a measure of heap allocation. The adapter verifies
the whole batch before releasing one native delta per choice. Conflicting
identities, incomplete streams, malformed siblings and genuine overflows
must never reach approval. Staged progress grants no execution authority.

## Trust and delivery

The host configures the ModelKit endpoint. A streaming tool request gets a
fresh nonce in `x-agentos-staged-progress`. ModelKit keeps this header off
provider requests. It supplies an in-process Shelf context only to the
registered DeepSeek Chat Completions adapter. The adapter emits an SSE
comment of the form `: lite-oneapi-staged-v1 <nonce> <units> <receivedMs> <stagedMs>`.
The HTTP client consumes it before the SDK. A valid signal only advances the
local watchdog. Losing one signal is harmless when a later cumulative
counter arrives within the idle window.

Each additional identical value fragment can be legitimate. Only the first
16 consecutive identical fragments receive idle credit. All fragments are
preserved for the original parser, buffer limit and final tool validation.
Replayed or regressing counters get no credit. Fixed model and run deadlines
remain in force.
