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
  Lexend for text, Plus Jakarta Sans for titles and headline figures (`font-serif` / `font-figure`),
  Fraunces italic (`font-accent`) only for one accent word in a hero headline; mint page, white
  outlined cards with 24px corners, forest `#1E6B3F` as the action colour, pill-shaped status labels
  with tinted outlines, sentence-case labels (no tracked capitals). Buttons are raised: a darker lip
  under the face (`.btn-primary`/`.btn-secondary`). Every page opens with the dark green
  `ui/PageHeader` hero; actions passed to it are restyled by `.hero-actions` (direct children only).
  `ui/Modal` renders into `<body>` through a portal, so a card's transform/filter (a hover lift)
  cannot trap or clip a dialog opened from inside it. A hand-made `fixed` overlay would be
  trapped: use `ui/Modal`.
  Section headings are raised pills: `.heading-pill` (+ `-icon`, `-text`; `ui/Panel` draws one) and
  the smaller `.section-label` for sub-sections inside a card. Sidebar and header are floating
  rounded containers. Small Tailwind sizes are one step up (`fontSize` in `tailwind.config.js`).
  Motion (`animate-spin-slow`, `float`, `glow`…) is decoration only and always paired with
  `motion-reduce:animate-none`.
  Tokens in `tailwind.config.js`; `.btn-*`/`.card`/`.input`/`.label`/`.eyebrow`/`.kicker`/`.th`/`.chip`
  in `index.css`. Use the named tokens (`forest`, `ink`, `body`, `muted`, `line`, `mint`, `sage`, `clay`,
  `ochre`, `steel`, `neutral`) and radii (`rounded-card`/`tile`/`btn`/`field`) in new markup. The older
  names `brass`, `cream`, `paper`, `sand` and the `gray`/`primary` scales are remapped to the same
  greens so older pages follow it. Tabs are the segmented `ui/Tabs` (or its `tabClass`).
  Base size is `html { font-size: 18px }` — everything is in rem, so that one value scales the panel.
  Icons sit on a rounded tile (`.icon-tile`); each page's icon lives once in `NAV` (`Sidebar.jsx`) and
  `ui/PageHeader` draws it beside the title automatically, with the page's sidebar section in a pill
  above (`eyebrow` overrides it, `footer` adds a row under the description). `ui/StatStrip` items and
  `ui/Panel` take an optional `icon`. PageHeader keeps actions on the title's line and puts the
  description on its own full-width row starting under the title — do not hand-place buttons next to
  a long paragraph. StatStrip tiles are compact (icon, label, ~1.45rem figure); keep page figures at
  that size rather than drawing oversized numbers.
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
