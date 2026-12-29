# Personal settings live outside the skill

Reinstalling or updating a skill replaces its whole folder, so edits made inside it are lost, and private notes kept there could be published by accident. The public repo is therefore the only source of the skill, and everything personal (model choices, project notes, test kits) lives in `~/.config/code-squad/`, where a role's line replaces the default for that role only.

## Considered Options

- **A private master copy with a cleaned public export:** rejected because the two versions drift, and every export is a chance to leak private details.
- **Editing the installed files:** rejected because the next update wipes them.
