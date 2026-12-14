# Diagrams

| File | What it shows |
| --- | --- |
| `architecture.svg` / `.png` | Pipeline: generator → raw → staging → analytics → tests → Power BI |
| `source_erd.svg` / `.png` | The source systems as exported (normalized, 3NF-style): keys and cardinality |
| `star_schema.svg` / `.png` | The reporting model: 2 facts, 5 shared dimensions, one-to-many relationships |

SVG renders on GitHub; PNG is for slides and the demo video.

To regenerate:
- Architecture and source ERD are Mermaid files (`*.mmd`). Render with
  `npx -p @mermaid-js/mermaid-cli mmdc -i architecture.mmd -o architecture.svg`, or paste them into mermaid.live.
- The star schema is drawn by `python docs/diagrams/make_star_schema.py` (run from the repo root);
  convert to PNG with any SVG tool.
