"""The autonomous farm agent: one round at a time (docs/AGENT-IMPLEMENTATION.md section 3.1).

POST /agent/step returns the model's next tool calls, checked, or its summary. The Node API
runs the loop, the policy and every write; this service holds no state between rounds.
"""
from __future__ import annotations

from fastapi import APIRouter, HTTPException

from app.models_agent import AgentStepRequest, AgentStepResponse
from app.services import agent as svc
from app.services import llm

router = APIRouter(prefix="/agent", tags=["agent"])


@router.post("/step", response_model=AgentStepResponse,
             summary="The farm agent's next tool calls (checked) or its summary",
             responses={422: {"description": "AGENT_BAD_TOOL_CALL, or a request outside the contract"},
                        503: {"description": "LLM_NOT_CONFIGURED, or no model could be reached"}})
def step(req: AgentStepRequest):
    if not llm.configured("agent"):
        raise HTTPException(503, {"message": "The farm agent's language model is not configured "
                                             "(ASSISTANT_AGENT_CHAIN and its key).",
                                  "code": "LLM_NOT_CONFIGURED"})
    try:
        return svc.step(req)
    except svc.AgentBadToolCall as err:
        raise HTTPException(err.status, {"message": str(err), "code": err.code}) from err
    except llm.LlmError as err:
        raise HTTPException(err.status, {"message": str(err), "code": err.code}) from err
