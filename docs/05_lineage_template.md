# Lineage (template)

Draw how data flows from the source files to your metric view (and to the dashboard, if you build one). One diagram. A Mermaid diagram in this file is enough.

```mermaid
flowchart LR
    A[source files] --> B[src tables]
    B --> C[stg_ tables]
    C --> D[int_ cleaned]
    C --> R[rej_ rejects]
    D --> E[mart fact and dimensions]
    S[shared dimensions] --> E
    E --> F[metric view]
    F --> G[queries and optional dashboard]
```

Replace the boxes with your real table and file names. Mark where the tests run and where the watermark is kept.
