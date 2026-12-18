# Third-party notices

Murmur builds in, or downloads, the following. Their licenses apply to those parts.

## whisper.cpp and ggml

The speech-to-text engine, built into Murmur.app from source (`scripts/whisper.sh`, version 1.9.4).
https://github.com/ggml-org/whisper.cpp

```
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Whisper models

The speech models (for example large-v3-turbo) are OpenAI's Whisper models converted for whisper.cpp. Murmur
downloads them on first run from https://huggingface.co/ggerganov/whisper.cpp and checks each one's SHA-256. They
aren't part of this repository or the installer. OpenAI released Whisper and its model weights under the MIT
License: https://github.com/openai/whisper/blob/main/LICENSE

## Ollama (optional)

AI cleanup and meeting notes can use a model running in Ollama, which you install yourself. Ollama and its models
aren't part of Murmur and come with their own licenses: https://ollama.com
