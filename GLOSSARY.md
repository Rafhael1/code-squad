# Code squad

A coordinated group of AI coding agents that takes a software request to one merge-ready pull request, spending as few tokens as it can.

## Language

**Request**:
A piece of software work the user asks for, ending in one pull request however many tickets it covers.
_Avoid_: Job, task, project

**Maestro**:
The coordinator that owns a **Request** from intake to its pull request and hands the work to **Workers**.
_Avoid_: Manager, PM, orchestrator

**Role**:
One of the seven job definitions in the squad: `forge`, `prism`, `spec-writer`, `atlas`, `breaker`, `security-reviewer` and `design-critic`.
_Avoid_: Specialist, agent, persona

**Worker**:
A running session of one **Role**, started by **Maestro** for one **Request**.
_Avoid_: Specialist, agent, bot

**Engineer**:
A **Worker** whose **Role** is `forge` or `prism`, the only two that write production code.
_Avoid_: Developer, builder

**Reviewer**:
A **Worker** whose **Role** is `security-reviewer`, `breaker` or `design-critic`. It runs only with the user's yes, side by side with the other approved ones.
_Avoid_: Critic, tester, QA

**Track**:
The level of care a **Request** gets: Small, Standard or High risk.
_Avoid_: Mode, size, tier
