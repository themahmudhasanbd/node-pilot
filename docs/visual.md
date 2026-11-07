# Visual / UX Direction

## Layout Structure
- **Bottom nav** with 4 tabs: Servers, Stats, Terminal, More(Services/About)
- Server list = card grid, each card shows hostname, IP, status dot (green/red), last-seen ping
- Detail view per server with quick actions (reboot, stats refresh, open terminal)
- Floating Action Button (FAB) for "Add Server" on Servers tab

## Key Screens (Phase 1)
1. Splash (logo + app name)
2. Servers list (empty state illustration if no servers added)
3. Add/Edit Server form (host, port, username, auth type toggle password/key, key file picker or paste)
4. Server detail dashboard with stats cards
5. Terminal (dark, syntax-highlighted command echo, scrollable output, input bar)
6. Process list (sortable, kill button per row)
7. Service list (systemd units, restart/stop rules)

## Theme Tokens
- `bg`: #0B1020 (deep navy)
- `surface`: #151B2E
- `card`: #1B2438
- `text-primary`: #E6EBF5
- `text-secondary`: #8D97AD
- `primary`: #6366F1 (indigo-500)
- `accent`: #22D3EE (cyan-400)
- `success`: #34D399
- `danger`: #F87171
- `warning`: #FBBF24
