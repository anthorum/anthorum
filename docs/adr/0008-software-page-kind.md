# 0008 - Software is a core page kind

- Status: accepted
- Date: 2026-12-13

## Context

Incoming's New pages? suggested Nextcloud and TikTok as organizations. The owner: "Nextcloud is an organisation and software". The vault holds many apps, tools and services (Nextcloud, TikTok, Ollama, Unsloth), but the core kinds were person, organization, place, website, event and project, so the local model and the card could only call them organizations, and Change type offered no better kind.

## Decision

- `software` joins the core entity kinds (`entityNoteKinds`, core ontology class `software`, `is_a: thing`, field `link`), the kinds New pages? may propose (`_pageTypes`), the Change type chips, New entity and missing-page creation.
- The enrich worker's mention types include `software`; its prompt says a name that is both a company and its product is software when the line is about using it, organization when it is about the company.
- A page still has one kind. A company and its product are two pages when both matter (an organization page for the company, a software page for the app), linked as the user likes.

## Consequences

- Old mention sidecars keep their `organization` votes until the worker re-reads those days; Change type fixes a card at once.
- `software` pages no longer get the "unknown kind" validation warning.
