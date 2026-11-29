# CuePip Product

## Register

product

## Users

CuePip is for a Mac user who learns from courses, articles and videos and wants to recall the ideas without reopening the source. Their starting material might be a lecture note, an excerpt from a transcript or a paragraph they highlighted. Vocabulary and grammar are useful secondary cases, not the organizing premise. The user works locally, expects fast keyboard-driven capture, and wants review to fit into a daily routine without an account, server, or synchronization setup.

## Product Purpose

CuePip turns a selected piece of learning material into questions the learner can answer later. AI can propose cards; the learner checks the wording, chooses what enters the local library and reviews it on a per-card schedule. Success means the user can capture first, organize later, trust exports as real backups, and understand exactly what needs attention today.

## Brand Personality

Quiet, precise, dependable. The interface should feel like a well-made native Mac utility: focused enough for repeated work, warm enough to invite a daily return, and explicit about every operation that changes data.

## Anti-references

- No SaaS landing-page heroes inside the application.
- Use native frosted-window materials and Liquid Glass for navigation and commands; no blurred color blobs or gradients used as hierarchy substitutes.
- No card grid where a native list, toolbar, inspector, or section is the clearer macOS affordance.
- No account, cloud synchronization, or required application server.
- No AI action that silently modifies an undefined scope.
- No isolated chatbot presented as the product's primary workflow.

## Design Principles

1. Put today's next action before descriptive metrics.
2. Capture must be faster than organizing; Inbox preserves that separation.
3. Prefer native Mac structure and keyboard efficiency over custom decoration.
4. Make data operations reversible, scoped, previewable, and honest about failures.
5. Let AI assist a selected context, while local application code remains in control of writes.

## Accessibility & Inclusion

Target WCAG 2.2 AA contrast where macOS semantic colors do not already provide stronger adaptation. Support keyboard navigation, VoiceOver labels and selected states, Dynamic Type behavior available to macOS, Reduce Motion, increased contrast, and interfaces that remain understandable without color alone.

## Collections, languages and Card Studio

The collection strip or a saved view changes the Library, Today queue and Review desk together. English and Japanese each offer vocabulary and grammar; Everyday Knowledge is for non-language cards. The Inbox and historical analytics remain shared. On first launch the interface follows the system; Settings can override it without changing the language of a saved card.

Card Studio is a two-stage workflow: material first, editable candidate cards second. macOS Services, a file drop and the keyboard command all enter that same workflow. Sending text to the chosen AI and saving selected cards are separate, explicit decisions. A dictionary already has fronts and backs and does not need an AI request. Never promise that an installed CLI is logged in or has remaining credit.

One global Add affordance routes to a quick inbox note, a hand-written card, or Card Studio. Existing direct keyboard shortcuts remain. Per-service model and reasoning choices are applied to real requests only after Save; default effort omits the parameter. Catalog discovery never starts an inference.

## External AI control
Local stdio MCP clients can use a bounded set of library, inbox and navigation tools. The running app remains the only writer. The MCP access control belongs under Data (not the model-provider settings), applies immediately, and can be revoked without closing either client. Card batch preview is read-only by default.
