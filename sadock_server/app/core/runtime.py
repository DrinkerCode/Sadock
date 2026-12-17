from __future__ import annotations

from typing import Any

from app.core.config import Settings
from app.parts.agent import AgentPart
from app.parts.calendar import CalendarPart
from app.parts.contacts import ContactsPart
from app.parts.context import ContextPart
from app.parts.conversation import ConversationPart
from app.parts.idea import IdeaPart
from app.parts.manager import PartManager
from app.parts.memory import MemoryPart
from app.parts.mood import MoodPart
from app.parts.news import NewsPart
from app.parts.notes import NotesPart
from app.parts.ping import PingPart
from app.parts.preferences import PreferencesPart
from app.parts.reminder import ReminderPart
from app.parts.scenario import ScenarioPart
from app.parts.takeout import TakeoutPart
from app.parts.task import TaskPart
from app.parts.vad import VadPart
from app.parts.voice import VoicePart
from app.parts.weather import WeatherPart
from app.services.asr import ASRService
from app.services.dashscope_asr import DashScopeASRService
from app.services.deepseek import DeepSeekClient
from app.services.news import NewsService
from app.services.tts import TTSService
from app.services.weather import WeatherService
from app.storage.local_store import LocalStore


def build_runtime(
    settings: Settings,
    store: LocalStore | None = None,
) -> dict[str, Any]:
    """Create the services and Part registry for one local gateway runtime."""
    runtime_store = store or LocalStore(settings.resolved_database_path)
    data_dir = settings.resolved_database_path.parent
    client = DeepSeekClient(settings, runtime_store)
    weather_service = WeatherService(settings)
    news_service = NewsService()
    asr_service = ASRService(settings, data_dir / "asr")
    dashscope_asr_service = DashScopeASRService(settings, data_dir / "asr")
    tts_service = TTSService(settings, data_dir / "tts")
    parts = PartManager()

    def register(part: Any, factory: Any = None) -> None:
        parts.register(part)
        if factory is not None:
            parts.register_factory(part.name, factory)

    register(PingPart())
    register(ContextPart(runtime_store), lambda: ContextPart(runtime_store))
    register(CalendarPart(runtime_store), lambda: CalendarPart(runtime_store))
    register(ReminderPart(runtime_store), lambda: ReminderPart(runtime_store))
    register(NotesPart(runtime_store), lambda: NotesPart(runtime_store))
    register(WeatherPart(weather_service), lambda: WeatherPart(weather_service))
    register(NewsPart(news_service), lambda: NewsPart(news_service))
    register(ContactsPart(runtime_store), lambda: ContactsPart(runtime_store))
    register(TakeoutPart(runtime_store), lambda: TakeoutPart(runtime_store))
    register(TaskPart(runtime_store), lambda: TaskPart(runtime_store))
    register(MoodPart(runtime_store), lambda: MoodPart(runtime_store))
    register(IdeaPart(runtime_store), lambda: IdeaPart(runtime_store))
    register(
        MemoryPart(runtime_store, client),
        lambda: MemoryPart(runtime_store, client),
    )
    register(PreferencesPart(runtime_store), lambda: PreferencesPart(runtime_store))
    register(ScenarioPart(runtime_store), lambda: ScenarioPart(runtime_store))
    register(VadPart(runtime_store, settings), lambda: VadPart(runtime_store, settings))
    register(
        VoicePart(
            settings,
            runtime_store,
            asr_service,
            dashscope_asr_service,
            tts_service,
            client,
        ),
        lambda: VoicePart(
            settings,
            runtime_store,
            asr_service,
            dashscope_asr_service,
            tts_service,
            client,
        ),
    )
    register(
        ConversationPart(client, runtime_store, parts),
        lambda: ConversationPart(client, runtime_store, parts),
    )
    register(AgentPart(parts), lambda: AgentPart(parts))

    return {
        "settings": settings,
        "store": runtime_store,
        "data_dir": data_dir,
        "deepseek_client": client,
        "weather_service": weather_service,
        "news_service": news_service,
        "asr_service": asr_service,
        "dashscope_asr_service": dashscope_asr_service,
        "tts_service": tts_service,
        "parts": parts,
    }


def rebuild_app_runtime(app: Any, settings: Settings) -> dict[str, Any]:
    """Hot-reload the gateway runtime while keeping the existing database."""
    runtime = build_runtime(settings, store=app.state.store)
    for key, value in runtime.items():
        setattr(app.state, key, value)
    if not hasattr(app.state, "connections"):
        app.state.connections = set()
    if not hasattr(app.state, "audio_sessions"):
        app.state.audio_sessions = {}
    return runtime
