# zBuild

**zBuild is a command-line tool that takes a GitHub issue and builds the change it asks for — requirements, design, tests, code, review — then merges it or opens a pull request.**

You point zBuild at an issue. It works through the same series of steps every time, using an AI model where a step needs judgement and plain scripts where it does not. Every step writes down what it found, and zBuild decides what happens next from those notes alone, so a run can be checked, resumed and explained.

## Start here

- **[[Installation]]** — get zBuild onto your machine.
- **[[Getting-Started]]** — run your first issue, step by step.
- **[[Configuration]]** — models, templates and per-repository settings.

## Learn how it works

- **[[Pipeline-and-Stages]]** — the steps a run goes through, and how they repeat.
- **[[CLI-Reference]]** — every command and flag.
- **[[Architecture]]** — how the engine, stages and plugins fit together.

## Reference

- **[[Plugins]]** — one page per plugin (the code a step runs).
- **[[Mechanics]]** — one page per engine rule.

## Extend and operate

- **[[Writing-Plugins]]** — add a step of your own.
- **[[Troubleshooting]]** — when a run stops, and how to see why.
- **[[Release-Model]]** — how releases are numbered and cut.

## Roadmap

Work is organized into **initiatives** (GitHub [milestones](https://github.com/ezigus/zBuild/milestones)) and tracked on the **[zBuild Roadmap project](https://github.com/users/ezigus/projects/2)**.
