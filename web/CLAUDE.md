# web/ — React admin panel

Vite + React 18 + Tailwind + React Router + Axios + Recharts. Served by nginx on port 3000 in Docker.
Root rules: [../CLAUDE.md](../CLAUDE.md). API contract: [../docs/API.md](../docs/API.md).

```bash
npm run dev      # vite
npm run build
npm run preview
```

## Layout

```
src/api/        axios.js (base URL + token interceptor) · authApi · adminApi · agroApi
src/context/    AuthContext — session state
src/components/ ProtectedRoute · layout/{AdminLayout,Header,Sidebar}
                ui/{Badge,Modal,Pagination,Spinner,PageHeader,StatStrip,LogoMark}
src/pages/      Login · ResetPassword · Dashboard · Users · CropPipeline · TrainingData
                MarketPrices · KnowledgeBase · ManagerSalaryScale · Payouts · Profile
```

Routes are declared in `App.jsx`; everything except `/login` and `/reset-password` sits behind
`ProtectedRoute` inside `AdminLayout`.

## Rules

- **Always go through `src/api/axios.js`** so the auth interceptor applies. No bare `fetch`.
- **Admin-only surface.** Every page assumes role `admin`; the backend enforces it
  (`authenticate` + `authorize('admin')`). Never rely on hiding a button as the control.
- **Destructive actions need a confirmation and a reason note.** Suspend/reactivate, knowledge-base edits
  and model activation all land in an audit log — the reason is what makes that log worth having
  (SRS FR10.7, NFR-S5).
- **Knowledge-base writes are versioned server-side.** The UI must not offer a "delete history" or
  "overwrite silently" affordance.
- **Numbers from the API arrive as strings** (`pg` DECIMAL). `Number(...)` before arithmetic or charting.
- Tailwind utilities inline; reach for `src/components/ui/` before writing a new primitive.
- **Look:** the phone app's green theme (`cropsify/lib/manager_theme.dart`, used by every role) —
  Lexend throughout, mint page, white cards with 24px corners and a soft shadow, forest `#1E6B3F` as
  the one action colour, pill-shaped status labels, sentence-case labels (no tracked capitals).
  Tokens in `tailwind.config.js`; `.btn-*`/`.card`/`.input`/`.label`/`.eyebrow`/`.kicker`/`.th`/`.chip`
  in `index.css`. Use the named tokens (`forest`, `ink`, `body`, `muted`, `line`, `mint`, `sage`, `clay`,
  `ochre`, `steel`, `neutral`) and radii (`rounded-card`/`tile`/`btn`/`field`) in new markup. The older
  names `brass`, `cream`, `paper`, `sand` and the `gray`/`primary` scales are remapped to the same
  greens so older pages follow it. Tabs are the segmented `ui/Tabs` (or its `tabClass`).
  Chart colours: fixed per entity in TaskInsights/FinancialOversight, checked with a palette validator.
- Page titles: a page that draws its own `<h1>` (via `ui/PageHeader`) must be listed in `OWN_HEADING`
  in `AdminLayout.jsx`; any page not listed there gets its title from `TITLES` in `Header.jsx`.
- Match the existing page structure when adding one — header, filters, table/cards, pagination.

## Scope note

`web/` is frequently declared **off-limits** in task instructions while backend or mobile work is in
flight. Check the request before editing anything here.

## What is not built

Every Module 10 feature now has a page. `Moderation.jsx`, `Settings.jsx` (flags, parameters, integration
status — never a key's value), `ReportSchedules.jsx`, the Announcements tab in `Support.jsx`, and
`components/ExportButton.jsx` (CSV/PDF) on Dashboard, TaskInsights and FinancialOversight. See
[../docs/SRS-COVERAGE.md](../docs/SRS-COVERAGE.md#module-10--web-admin-panel).
