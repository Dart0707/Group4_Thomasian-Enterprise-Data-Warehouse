# Dashboard quick start (optional)

A dashboard is **optional** in the project. Your governed metric, defined once in a view, is what is graded. Build a dashboard only if your group has time.

Any of the three tools is accepted: Metabase (free edition), Apache Superset or Evidence. Metabase is the fastest to start.

## Metabase with Docker

Docker is part of the course setup. In a terminal:

```
docker run -d -p 3000:3000 --name metabase metabase/metabase
```

Wait a minute, then open `http://localhost:3000` and make the first account (it stays on your laptop).

Add your database: **PostgreSQL**, database name `tedw`, port `5432`, your PostgreSQL user and password.
For the host, use `host.docker.internal` on Windows and macOS. On Linux, start the container with
`--add-host=host.docker.internal:host-gateway` added to the command above and use the same host name.

If Metabase cannot connect, PostgreSQL is probably listening only on `localhost`. Ask the Performance Tuner or your
teacher before changing `postgresql.conf`.

## What to build

1. Define your governed metric **once**: a view in schema `mart`, or a Metric in Metabase.
2. Build a few charts that answer your business questions. Every chart that shows the metric uses that one definition.
3. Put them on one dashboard. Take a screenshot for the PDF (item 5.4).
4. Save the export or project file of the dashboard in your repository under `dashboard/`.

To stop Metabase: `docker stop metabase`. To start it again: `docker start metabase`.

## An example to follow

`docs/dashboard_example.png` shows a finished dashboard for a different, made-up office (a campus shuttle). Yours can
be simpler. What to copy from it:

1. **The title is the question** the dashboard answers, with the mart, the term and the load date under it.
2. **The governed metric is the headline number.** One definition, read from one view.
3. **One chart per business question,** and the chart title says the question. A line for change over time.
4. **Sorted bars with the values written on them.** The parts add up to the headline number.
5. **A footer** names the source view, the filter and the metric definition.

Keep to one color for one measure, start every axis at zero, and never put two different scales on one chart.
