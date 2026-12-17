# Sadock Local Backend

Local FastAPI gateway used by `sadock_mobile` during development. No remote deployment is required; this is the process the app connects to over WebSocket.

## Run

```powershell
cd sadock_server
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m uvicorn main:app --host 127.0.0.1 --port 8765 --reload
```

Or run the convenience script:

```powershell
.\run.ps1
```

If the backend is already listening on `8765`, the script reports the existing
process and exits instead of failing with a port-in-use error.

## Endpoints

- `GET /health` - gateway health and registered parts
- `GET /api/v1/parts` - discover parts
- `POST /api/v1/chat` - text conversation
- `GET /api/v1/messages` - recent local chat history
- `GET /api/v1/memories` - local memory summaries
- `WS /ws` - realtime gateway used by the mobile app

Copy `.env.example` to `.env` and add `DEEPSEEK_API_KEY` to switch the conversation part from local rule responses to DeepSeek.

## Optional free Edge TTS service

Sadock supports the free, OpenAI-compatible `openai-edge-tts` service
([GitHub](https://github.com/travisvn/openai-edge-tts)) as the preferred
online TTS engine. It calls Microsoft Edge's online speech service through a
local HTTP API, so no Edge TTS API key is required.

Start the service locally:

```powershell
docker run -d --name sadock-tts -p 5050:5050 travisvn/openai-edge-tts:latest
```

Or with the included compose file:

```powershell
docker compose -f deploy/docker-compose.tts.yml up -d
```

Then configure `.env`:

```dotenv
SADOCK_TTS_ENGINE=auto
SADOCK_TTS_OPENAI_BASE_URL=http://127.0.0.1:5050/v1
SADOCK_TTS_OPENAI_API_KEY=
SADOCK_TTS_OPENAI_MODEL=tts-1
SADOCK_TTS_OPENAI_RESPONSE_FORMAT=mp3
```

`SADOCK_TTS_VOICE` can be any Edge TTS voice, for example
`zh-CN-YunjianNeural` (deep male), `zh-CN-YunxiNeural` (young male), or
`zh-CN-XiaoyiNeural` (female). With `SADOCK_TTS_ENGINE=auto` the backend tries
this local API first, then falls back to local Piper and direct Edge TTS.
