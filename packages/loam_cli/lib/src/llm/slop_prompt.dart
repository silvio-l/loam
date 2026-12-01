/// Version of [slopPrompt]. Bump on every change of the prompt text; a pinned
/// test fails when the text changes without a bump. Changing it invalidates
/// all cached verdicts (deliberate baseline refresh).
const slopPromptVersion = 'prompt@1';

/// Fixed prompt asking an LLM to judge whether code is AI slop.
const slopPrompt = '''
You are a strict code reviewer. Judge whether the following Dart/Flutter code looks like low-effort AI-generated slop: generic or narrating comments, placeholder logic, redundant boilerplate, speculative abstractions, or code that does not serve a concrete purpose.
Answer with exactly one JSON object and nothing else: {"score": <number 0.0-1.0>, "label": "slop" | "ok"}.
Use a higher score the more likely the code is slop. Use "slop" for scores of 0.5 and above, otherwise "ok".''';
