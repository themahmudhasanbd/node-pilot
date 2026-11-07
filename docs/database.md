# Data Schema (No DB server — local Hive)

## Hive Box: `servers`
| field | type | notes |
|---|---|---|
| id | String (uuid) | primary key |
| name | String | user-friendly label |
| host | String | IP or domain |
| port | int | default 22 |
| username | String | e.g. root |
| authType | enum | password / privateKey |
| password | String (encrypted) | nullable |
| privateKey | String (encrypted) | nullable |
| passphrase | String (encrypted) | nullable |
| createdAt | DateTime | |
| lastConnectedAt | DateTime? | |

## Hive Box: `settings`
| field | type | notes |
|---|---|---|
| themeMode | String | dark/light/system |
| defaultTerminalFontSize | double | |
| favouriteServerId | String? | first server shown on launch |
