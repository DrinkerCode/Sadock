from __future__ import annotations

from typing import Any

import httpx

from app.core.config import Settings


WEATHER_CODES = {
    0: "晴",
    1: "大部晴朗",
    2: "多云",
    3: "阴",
    45: "雾",
    48: "雾凇",
    51: "小毛毛雨",
    53: "毛毛雨",
    55: "强毛毛雨",
    61: "小雨",
    63: "中雨",
    65: "大雨",
    71: "小雪",
    73: "中雪",
    75: "大雪",
    80: "阵雨",
    81: "强阵雨",
    82: "暴雨",
    95: "雷阵雨",
    96: "雷阵雨伴冰雹",
    99: "强雷暴",
}


class WeatherService:
    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    async def get(self, latitude: float | None = None, longitude: float | None = None) -> dict[str, Any]:
        lat = latitude if latitude is not None else self.settings.weather_latitude
        lon = longitude if longitude is not None else self.settings.weather_longitude
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                response = await client.get(
                    "https://api.open-meteo.com/v1/forecast",
                    params={
                        "latitude": lat,
                        "longitude": lon,
                        "current_weather": "true",
                        "daily": "weathercode,temperature_2m_max,temperature_2m_min",
                        "timezone": "auto",
                        "forecast_days": 3,
                    },
                )
                response.raise_for_status()
                data = response.json()
            current = data.get("current_weather", {})
            daily = data.get("daily", {})
            weathercode = int(current.get("weathercode", 0))
            forecast = []
            for index, day in enumerate(daily.get("time", [])[:3]):
                code = daily.get("weathercode", [])[index]
                forecast.append(
                    {
                        "date": day,
                        "condition": WEATHER_CODES.get(int(code), "未知"),
                        "high": daily.get("temperature_2m_max", [])[index],
                        "low": daily.get("temperature_2m_min", [])[index],
                    }
                )
            return {
                "source": "open-meteo",
                "latitude": lat,
                "longitude": lon,
                "current": {
                    "temperature": current.get("temperature"),
                    "wind_speed": current.get("windspeed"),
                    "condition": WEATHER_CODES.get(weathercode, "未知"),
                },
                "forecast": forecast,
            }
        except Exception:
            return {
                "source": "local",
                "latitude": lat,
                "longitude": lon,
                "current": {
                    "temperature": 24,
                    "wind_speed": 8,
                    "condition": "多云",
                },
                "forecast": [
                    {"date": "今天", "condition": "多云", "high": 27, "low": 21},
                    {"date": "明天", "condition": "小雨", "high": 25, "low": 20},
                    {"date": "后天", "condition": "晴", "high": 29, "low": 22},
                ],
                "note": "网络天气不可用，使用本地默认数据",
            }
