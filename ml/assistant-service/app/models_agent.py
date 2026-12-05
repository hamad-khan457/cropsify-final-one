"""Schemas for POST /agent/step: one round of the autonomous farm agent (docs/AGENT-IMPLEMENTATION.md).

The Node API runs the loop and owns every record; this service only asks the model what to
do next. The run is stateless: the backend sends the whole transcript every round. Parcels,
tasks and people are references (p1, t1, u1): no id, name or phone ever comes in.
"""
from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, Field

# Limits (docs/AGENT-IMPLEMENTATION.md section 5). The backend stops at 4 rounds; a round
# may hold several calls, so the transcript allows more than 4 entries.
MAX_TOOLS = 10
MAX_TRANSCRIPT = 24
MAX_TOOL_RESULT = 4000
MAX_CONTEXT_LINES = 30
MAX_CALLS_PER_ROUND = 6


class Trigger(BaseModel):
    type: str = Field(min_length=2, max_length=40, pattern=r"^[a-z_]+$",
                      description="daily_review, stage_change, weather_alert, heavy_rain, satellite_stress, "
                                  "task_overdue, budget_threshold, manual")
    reason: str = Field(min_length=1, max_length=500, description="e.g. 'rain 18 mm recorded yesterday on p1'")
    at: str | None = Field(None, max_length=40, description="When it fired (ISO 8601, UTC).")


class ToolSpec(BaseModel):
    name: str = Field(pattern=r"^[a-z][a-z_]{1,39}$")
    description: str = Field(min_length=1, max_length=1500)
    parameters: dict[str, Any] = Field(default_factory=lambda: {"type": "object", "properties": {}},
                                       description="JSON Schema of the arguments (an object).")
    write: bool = Field(False, description="A write tool: its free-text arguments get the number check.")


class ToolCall(BaseModel):
    id: str = Field(min_length=1, max_length=120)
    name: str = Field(min_length=1, max_length=40)
    arguments: dict[str, Any] = Field(default_factory=dict)
    extra_content: dict[str, Any] | None = Field(
        None, description="Opaque, from the model (Gemini's thought signature): send it back unchanged.")


class TranscriptEntry(BaseModel):
    role: Literal["assistant", "tool"]
    content: str | None = Field(None, max_length=MAX_TOOL_RESULT,
                                description="An assistant's text, or a tool's result (JSON text).")
    tool_calls: list[ToolCall] = Field(default_factory=list, max_length=MAX_CALLS_PER_ROUND)
    tool_call_id: str | None = Field(None, max_length=120, description="For a tool entry: the call it answers.")
    name: str | None = Field(None, max_length=40, description="For a tool entry: the tool's name.")


class AgentStepRequest(BaseModel):
    triggers: list[Trigger] = Field(min_length=1, max_length=6,
                                    description="Why the agent woke; triggers for one parcel within the hour are merged.")
    lang: Literal["en", "ur"] = Field("en", description="The language of the run's summary (the landowner's).")
    context: list[str] = Field(default_factory=list, max_length=MAX_CONTEXT_LINES,
                               description="Facts the backend states up front: parcel, today, the policy.")
    tools: list[ToolSpec] = Field(min_length=1, max_length=MAX_TOOLS)
    transcript: list[TranscriptEntry] = Field(default_factory=list, max_length=MAX_TRANSCRIPT)
    final: bool = Field(False, description="The last round: no tools are offered, the model must finish.")


class DroppedCall(BaseModel):
    name: str
    why: str


class AgentStepResponse(BaseModel):
    type: Literal["tool_calls", "done"]
    calls: list[ToolCall] = Field(default_factory=list)
    summary: str | None = None
    model: str | None = None
    usage: dict[str, int | None] = Field(default_factory=lambda: {"prompt": None, "completion": None})
    latency_ms: int | None = None
    prompt_version: str
    repaired: bool = Field(False, description="The model was asked again (bad call or unsupported number).")
    removed: list[str] = Field(default_factory=list,
                               description="Sentences taken out of write arguments: numbers not in the data.")
    dropped: list[DroppedCall] = Field(default_factory=list,
                                       description="Calls left out: still invalid after the repair, or emptied.")
    unbacked: list[str] = Field(default_factory=list,
                                description="Summary sentences taken out: they claimed a change no write call made.")
