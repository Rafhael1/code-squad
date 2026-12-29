# Breaker kit: Example Shop

Tell `breaker` how to get a throwaway copy of the app running, so it does not spend its time
budget finding out. Scripts can live in this folder too. `D` is a new folder in your scratchpad.

```bash
git worktree add --detach "$D/app" HEAD && cd "$D/app"
docker compose -p kit up -d --wait     # app on http://localhost:8080, empty database
docker compose -p kit down -v          # always, at the end
git worktree remove --force "$D/app"
```

- Sign up with any `@example.test` address. No email is sent.
- After each step, compare `GET /orders/:id` with the total you expect.
