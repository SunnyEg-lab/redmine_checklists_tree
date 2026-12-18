# redmine_checklists_tree

A Redmine plugin that adds hierarchical checklists (parent/child structure) to issues.

## Features

- **Parent-child checklist items** — organize checklist items in a two-level hierarchy
- **Cascade done state** — checking a parent checks all children; all children checked automatically checks the parent
- **Drag-and-drop reordering** — reorder items and change parent/child relationships via an overlay panel
- **Inline subject editing** — click any item label to edit it directly
- **History logging** — checklist changes are recorded in the issue journal
- **Email notifications** — notify watchers when a checklist item is checked/unchecked
- **Block issue closing** — optionally prevent closing an issue when checklists are incomplete
- **REST API** — list, show, create, update, delete and check/uncheck checklist items with an API key (see [REST API](#rest-api))
- **i18n** — English and Japanese included

## Tested Environment

| | Version |
|---|---|
| Redmine | 6.0.4.stable |
| Ruby | 3.3.8-p144 |
| Rails | 7.2.2.1 |
| Database | PostgreSQL |

> Other versions may work but have not been verified. Reports via Issues are welcome.

## Requirements

- Redmine 4.0 or higher (based on API compatibility; tested on 6.0.4)

## Demo

[![Demo Video](https://img.youtube.com/vi/dwyiGKmkh9A/0.jpg)](https://youtu.be/dwyiGKmkh9A)

## Screenshots

### Plugin Settings
| English | Japanese |
|---|---|
| ![Settings EN](docs/screenshots/settings_en.png) | ![Settings JA](docs/screenshots/settings_ja.png) |

### Issue Edit Form
| English | Japanese |
|---|---|
| ![Edit EN](docs/screenshots/edit_en.png) | ![Edit JA](docs/screenshots/edit_ja.png) |

### Drag & Drop Reorder
| English | Japanese |
|---|---|
| ![DnD EN](docs/screenshots/DnD_en.png) | ![DnD JA](docs/screenshots/DnD_ja.png) |

## Installation

1. Clone this repository into your Redmine `plugins` directory:

   ```bash
   git clone https://github.com/SunnyEg-lab/redmine_checklists_tree.git /path/to/redmine/plugins/redmine_checklists_tree
   ```

2. Run database migrations:

   ```bash
   bundle exec rake redmine:plugins:migrate RAILS_ENV=production
   ```

3. Restart Redmine.

## Permissions

Configure per-project in **Administration → Roles and permissions**:

| Permission | Description |
|---|---|
| `View checklists tree` | View checklist items on issues |
| `Done checklists tree` | Mark items as done/undone |
| `Edit checklists tree` | Add, edit, delete, and reorder items |

## REST API

Enable **Administration → Settings → API → Enable REST web service**. Authenticate with the `X-Redmine-API-Key` header (avoid `?key=`, which leaves the key in access logs). Both `.json` and `.xml` are supported.

| Method | Endpoint | Permission | Response |
|---|---|---|---|
| `GET` | `/issues/:issue_id/checklist_trees.json` | View checklists tree | `200`, all items of the issue |
| `GET` | `/checklist_trees/:id.json` | View checklists tree | `200`, one item |
| `POST` | `/issues/:issue_id/checklist_trees.json` | Edit checklists tree | `201`, the created item |
| `PUT` | `/checklist_trees/:id.json` | Edit checklists tree | `204` |
| `DELETE` | `/checklist_trees/:id.json` | Edit checklists tree | `204` |
| `PUT` | `/checklist_trees/:id/done.json` | Done checklists tree or Edit checklists tree | `200`, all items of the issue |

The user must also be able to see the issue (private issues, "own issues only" roles); otherwise `403` is returned.

Items are returned as a flat list ordered by `position`, then `id`. The hierarchy is given by `parent_id` (`null` for top-level items):

```json
{"checklist_trees":[
  {"id":10,"issue_id":123,"subject":"Prepare","is_done":false,"parent_id":null,"position":1,
   "created_on":"2026-12-18T09:00:00Z","updated_on":"2026-12-18T09:00:00Z"},
  {"id":11,"issue_id":123,"subject":"Step 1","is_done":false,"parent_id":10,"position":2,
   "created_on":"2026-12-18T09:00:00Z","updated_on":"2026-12-18T09:00:00Z"}
]}
```

### Check / uncheck an item

```bash
curl -X PUT https://redmine.example.com/checklist_trees/11/done.json \
  -H "X-Redmine-API-Key: $REDMINE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"is_done": true}'
```

- `is_done` accepts `true`, `"true"`, `"1"`, `1` (check) and `false`, `"false"`, `"0"`, `0` (uncheck). Any other value, or no value, returns `422` with `{"errors":["is_done must be true or false"]}` and changes nothing.
- It works the same as clicking the checkbox on the issue page: checking a parent checks all its children, unchecking a parent unchecks them, and checking/unchecking a child updates the parent. The change is recorded in the issue history under the API user's name (when **Save history on check change** is on), and a notification is sent according to **Send email notification on check change**.
- The response is the full item list of the issue (same as `GET /issues/:issue_id/checklist_trees.json`), so the items changed by the parent/child cascade are included.

### Create / update / delete

```bash
curl -X POST https://redmine.example.com/issues/123/checklist_trees.json \
  -H "X-Redmine-API-Key: $REDMINE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"checklist_tree": {"subject": "Step 2", "parent_id": 10, "position": 3}}'
```

- Attributes: `subject` (required, up to 512 characters), `position`, `is_done`, `parent_id`.
- `parent_id` must be a top-level item (an item without a parent) of the same issue; otherwise `422`. An item cannot be its own parent, and an item that has children cannot be given a parent (checklists are two levels deep).
- An item cannot be moved to another issue; `issue_id` is ignored.
- Unlike `done`, create, update and delete do not record issue history and do not cascade the done state between parents and children.
- Deleting a parent item also deletes its child items (on the issue page, the child items must be deleted first).

## Settings

Go to **Administration → Plugins → Redmine Checklists Tree** to configure:

- **Save history on check change** — record check/uncheck in the issue journal
- **Send email notification on check change** — notify watchers on check state changes
- **Block issue closing when checklists incomplete** — prevent closing if any checklist item is undone

## License

[MIT License](LICENSE)

Copyright (c) 2025 SunnyEg
