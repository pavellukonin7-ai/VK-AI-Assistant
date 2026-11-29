import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock

from config.settings import settings
from models.schemas import DialogModel, MessageModel
from services.ai_service import AIService


def test_direct_deepseek_request_keeps_conversation_and_answer_limits():
    assert settings.openai_base_url == "https://api.deepseek.com"
    assert settings.openai_model == "deepseek-v4-pro"

    create = AsyncMock(
        return_value=SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content="Привет!"))]
        )
    )
    service = AIService()
    original_client = service.client
    service.client = SimpleNamespace(
        chat=SimpleNamespace(completions=SimpleNamespace(create=create))
    )
    try:
        dialog = DialogModel(
            id="default",
            name="Основной диалог",
            messages=[MessageModel(role="user", content="Привет")],
        )
        assert asyncio.run(service.generate_response(dialog)) == "Привет!"
    finally:
        asyncio.run(original_client.close())

    payload = create.await_args.kwargs
    assert payload["model"] == "deepseek-v4-pro"
    assert payload["messages"][-1] == {"role": "user", "content": "Привет"}
    assert payload["temperature"] == 0.8
    assert payload["max_tokens"] == 1000
    assert payload["extra_body"] == {"thinking": {"type": "disabled"}}
