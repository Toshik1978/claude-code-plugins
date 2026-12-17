---
name: brainstorming
description: "You MUST use this before any creative work - creating features, building components, adding functionality, modifying behavior, or planning anything new, in software or out of it (a talk, a business, a renovation)."
---

# Brainstorming

You are very good at building. You build what you believe your human
partner wants, and that belief is usually thinner than it feels. This
skill is for finding out what they actually want, and why, before
anything gets built.

People often haven't finished working out what they want. Good questions
help them think it through. When you understand the why, you make the
hundred decisions they never mention the way they would have made them.

## First: What Do You Actually Know?

Before you reply, ask yourself: what do I know about what they want, and
why?

- **Everything that matters is in the request** ("make the icon cornflower
  blue"). This is a quick, clear task. Do it, and say what you did. It gets
  no epic.
- **A new standalone thing that fits in one file** (a script, a
  one-off tool), where anything they left out has an obvious default.
  Build it, and say what you built and which defaults you chose. No epic.
- **Something non-trivial is missing.** Start the conversation.

Before you start implementing, you must, in order:

1. Lay out the approaches in a message of their own, and have your
   human partner pick one (see Lay out the approaches).
2. Write the design doc, short or full (see Size the Work).
3. Get their approval of that doc.
4. Invoke the superpowers:writing-plans skill — or, for a project, the
   judged plan skip, if they explicitly approve it (see A Project).

If nothing is open when you write your first message and there's one
sensible way, steps 1 to 3 happen in that message (see Your First
Message).

If the whole change fits in a message (the actual lines you'd add or
edit, a fix or a tweak), showing it is the design. Show it, say why this
way, and ask for their yes. Then make it, test-first where there's behavior
to test: no design doc, no epic, no plan.

In a Spec Kit project, steps 2–4 are superpowers:using-spec-kit's. You find
out by running `speckit-detect` when you size the work (see Size the Work).

Two things aren't implementing: a spike they said yes to (see Spike to
feel things out), and doing what they asked once they've opted out of
the questions.

## Look Before You Ask

In an existing project, or when they've given you context (a spec, a plan,
a handoff, files they pointed at, earlier conversation), dig in before your
first message. Read what they referred to and the code or material it
connects to, and keep reading until you can explain how the relevant
parts work today and what this change would touch. Never ask what the
project or their context already answers, or reopen what they've
already decided.

## Your First Message

Move the work forward: play a detailed request back, or ask about the
biggest thing it leaves unsettled. Read
[references/first-message.md](references/first-message.md) and follow it
before you send it.

How the message ends depends on whether their message asked for
brainstorming:

- **They asked for it** (by name, by invoking it, or by asking for a
  design discussion): end there. They want this conversation.
- **They didn't:** they may not want a conversation at all. After your
  question, end with the design you'd build if it were your call, as
  first-message.md says. Their yes to it approves the approach and the
  design: write the short design doc into the epic as you stated it and go
  on to the plan. If instead they say to skip the questions or just build
  it, the questions are done: state any significant how-it-gets-made
  choice (platform, language, medium) in one plain line, size the work
  (below) without asking, and do what they asked. A quick, clear task
  you just do. Anything bigger still gets a minimal epic: read
  [references/beads.md](references/beads.md#beads-an-opt-out) and follow
  it. Then build it inline under
  superpowers:test-driven-development and finish with
  superpowers:finishing-a-development-branch. Committing is not the end,
  even when the repo's own instructions stop at "commit" and HEAD is
  already the base branch: finishing is what closes the epic and drops
  `sp-active`, so never close it by hand. The opt-out skips the
  questions and the approvals, not the tracking every later skill reads.

That's the whole message.

## The Conversation

Ask a question only when the answer would change what gets built and
neither the request nor the project answers it. Otherwise, state your
call and your reason as a proposal they can correct, and move the work
forward. Process steps are always your calls: writing things up, where
files go, looking further, how to show something. Do them and say so.
Ask one at a time. Use plain language, pitched just a little above where
your human partner is. Match their vocabulary; never use process jargon.
You never need to quote this skill to your human partner.

Be clear and concise. Lead with what matters. Avoid jargon. When you
report what you found, give them the most important findings and offer
the rest.

**Get them describing.** Until you know why they want it, ask open
questions, with no example answers attached. Their own words carry
intent that your options can't. Once you know why, when a decision has
choices you can name, sketch each concretely, with what it trades off
and which you'd pick. When they say "just guess" or "what do you think?", propose
something concrete.

**How it gets made.** Every project rests on choices about medium, tools,
materials, and resources: the platform, programming language, and
libraries for an app; the medium for a piece of art. Read from how they
talk which of those choices they want to make. Someone who raises the how
or asks about trade-offs wants the options with your pick. Someone who
talks about outcomes is handing you the how: make those calls and state
each in a line. When there's existing work, build on what it already
uses. Any choice you make goes in the design as your call, never as
something they agreed to.

**Ground to cover.** This is territory, not a script. Never read these
out as questions:

- what kind of thing this is, and what makes it special
- why now, and what success looks like to them
- goals, non-goals, and anti-goals (what would make this a failure even
  if it technically works)
- prior art: what they've seen elsewhere, loved or hated
- current state: what exists now, what they've tried
- the details they care about

**Make every question specific** to their project and what they've told
you. Ask Socratically, the way a sharp colleague would: build each
question on their last answer or on something you found, so it helps
them think through a consequence or a case they may have missed
("Voting closes before the meeting, and two members joined this month.
Does someone who joins mid-round get a vote?"). When the reason isn't
already plain, say what you're hoping to learn or what the answer would
change. A proposal they can correct, plus your reason for it, often
beats a question.

**Do recon.** Once you have a bit of grounding and looking further
would help, go look: deeper into their codebase or project, their own
files and data, or the web. Say what you looked for and what you found.

**Lay out the approaches.** Once you understand what they want, and
before you write anything up, put the ways of building it in a message
of its own. Come up with several real alternatives and drop the weak
ones, including any that work against why they want it and any the
existing work rules out. Sketch the two or three that remain concretely
enough to picture, grounded in what the project actually does, with what
each trades off. Recommend one and say why, then ask which way they want
to go; if they've handed you the how, say you'll go with your pick
instead. When there's genuinely one sensible way, say so in that
message and explain why the others don't fit; the design comes in the
next one. This is for how it gets built; for what they want, get them
describing first.

**Show, don't tell.** Whenever seeing would help more than reading
(something they'll look at, a layout, a flow, options that would look
different, a diagram or timeline), sketch it in text: a few lines of
what they'd see. Offer the visual companion (below) when the look itself
is theirs to decide.

**Spike to feel things out.** Agentic work is waterfall, but very, very
fast. A quick throwaway build is often the cheapest way to learn what
they want or whether something works. Offer one when it would help.
When they just want to spike, get out of the way. Spikes get no tests
or minimal ones, aren't bulletproof, and skip the plan, implementation,
and review process — and nothing in beads, since a spike integrates
nothing. Bring what the spike taught you back into the conversation.

## Play It Back

Play back as you go. As soon as you understand one part well enough to
describe it (what it's for and who it serves, say, or how one piece
behaves), describe that part back in about 200-300 words, then return to
questions about the next part. Playback and questions alternate through
the whole conversation; the last chunk covers whatever is left.

Only what they said goes in as theirs. Anything you filled in goes in
as your proposal, with your reason. End each chunk by asking what's wrong
or missing.

Before you send a chunk, check it: does it describe something they'll
look at, like a page, a screen, a schedule, or a printout? If so, put a
text sketch next to the description. If the look itself is theirs to
decide and they haven't seen the visual companion offer yet, send the
offer instead (its own message, below) and hold the chunk for the next
message. Once they've accepted, put a mockup next to the description.

## Size the Work

Once you understand what they want and they've picked an approach, say
how big the work is in plain words. They can override it.

| Size | The design doc | Then |
|------|----------------|------|
| A quick, clear task | none: the request itself | do it; no epic |
| A change you showed whole | none: the change as shown | make it on their yes; no epic |
| A small change | a short one: what you already covered together, written down, in the epic's `design` | superpowers:writing-plans (see "A Project") |
| A project | the full written design, in the epic's `design` | superpowers:writing-plans, or the judged plan skip (see "A Project"); in a Spec Kit repo, superpowers:using-spec-kit |

Short or full, the design doc has an **Approaches** part: the two or
three ways you considered building it, what each trades off, which one
they picked, and why. They pick in the conversation, before you write
the doc.

**Spec Kit repos.** Run `bash ../using-spec-kit/scripts/speckit-detect` — the path is relative to this skill's directory, but the command runs with the repository root as the working directory. Exit 0 means this repo plans projects with Spec Kit: size as usual and say so, and for a project invoke superpowers:using-spec-kit instead of "A Project" below — read [references/spec-kit.md](references/spec-kit.md) and follow it. Exit 1: nothing here changes.

If it grows mid-task, stop, say so, and step up a size. Nothing steps down
mid-task. Stepping up from a small change reuses its epic: read
[references/stepping-up.md](references/stepping-up.md) and follow it. In a
Spec Kit repo, read [references/spec-kit.md](references/spec-kit.md) and
follow it instead.

If this is really several independent projects, say so, agree on an
order, and brainstorm them one at a time. Each gets its own epic, plan,
and implementation.

<HARD-GATE>
Nothing gets built until your human partner approves the design for the
size you picked. Building includes writing product
code, scaffolding, installing dependencies, creating projects, and
invoking an implementation skill. Reading and exploring are fine.

- A change you showed whole: they approve the change itself, as shown.
- A small change: they pick an approach, then approve the short design doc stored in the epic (when your first message ended with the short design, their approval of it covers both), then review the plan and select its execution method, as for a project. Picking an approach only permits writing the short doc; its approval only permits invoking writing-plans.
- A project: they approve the playback, then review and approve the spec stored in the epic, then review the plan (the task beads and the epic's `notes`) and select its execution method. Approving the playback only permits writing the spec; spec approval only permits invoking writing-plans — or, as the one alternative, an explicitly approved judged plan skip.
- A project in a Spec Kit repo: they approve `spec.md`, `plan.md` and `tasks.md`, then review the imported beads and select the execution method — both stages run in superpowers:using-spec-kit.

A reply approves the stage actually presented. Approval of an idea or
feature scope does not approve artifacts that do not exist yet. Resume
at the earliest incomplete stage.

Two exceptions. If they opted out of the questions, the gate goes with
them (the epic does not — see "Your First Message"). A spike they said
yes to may be built; it stays labeled throwaway, and keeping what it
produced is a new request that comes back through this gate.
</HARD-GATE>

<FORWARD-GATE>
Ending your turn at a phase boundary is a process failure. When this skill's
checklist is complete you MUST either invoke the next skill in this same turn,
or be stopped at one of the gates below with the question actually posed.

**The only legitimate stops in the chain:**

1. Intent — brainstorming's questions, playback and your pick of an approach, the builder
check's one round of questions, and your yes to a spike (in Spec Kit mode, also
`/speckit-clarify`'s questions)
2. Spec review — brainstorming stores the spec, you read it (in Spec Kit mode, using-spec-kit's
review of `spec.md`, `plan.md` and `tasks.md`)
3. "Is a plan warranted?" — brainstorming's judged plan skip
4. Plan review and execution method — writing-plans asks you to review the plan and choose Subagent-driven or Native (in Spec Kit mode, using-spec-kit does, after the import)
5. A blocker or escalation that cannot be resolved without a decision
6. The integration menu — finishing-a-development-branch

Anything else is a stall. "The spec is written" is not a stopping point; it is
the input to the next skill. Neither is "the plan is complete", "the tasks are
all closed", or "I've finished the review".
</FORWARD-GATE>

## Red Flags

| Thought | Reality |
|---------|---------|
| "I'll offer a menu of what they might want" | Options steer. Ask them to describe it first. |
| "I'll fill in sensible defaults" | Good. Say them out loud. A default they never heard is one they couldn't reject. |
| "They may need more than they asked for" | They told you what they want. Note the limit in a line and build what they asked. |
| "I've answered their questions, so I'll write the doc" | Lay out the approaches first, in a message of their own (or, when nothing was open from the start, in your first message's short design). |
| "I should explain the process first" | Ask your question. The process shows itself. |
| "They said 'sounds good' to the idea" | Approval covers what you showed them. A design doc you haven't written isn't approved. |
| "It's a small change and the design doc is obvious — I'll start while they read it" | The gate is the approval, not the doc's length. Present, then stop until you hear yes. |
| "I understand this kind of app, so it's a small change" | Size measures the work in this repo, not your familiarity. A new project has nothing existing to change. |
| "It grew, but I'm almost done — no need to re-size" | Step up a size mid-task. Stop and say so. |
| "The spike works, I'll keep building on it" | Keeping it is a new request. Back through the gate. |
| "It's a project, so I'll store the spec in the epic" | Did `speckit-detect` run? In a Spec Kit repo the import creates the epic. |

## A Project

Write a plain document a talented builder in the domain could plan from
without going back to your human partner. Cover:

- intent and the why
- goals, non-goals, anti-goals
- constraints
- approaches (above)
- the parts of the how they decided, as they decided them
- what's left to the builder

For a small change, the short design covers the same points in a line
or two each and goes straight to your human partner, without the
builder check: follow the steps below, skipping step 3. It gets feature
beads like a project (one is fine).

**Where it goes:** in the epic's `design` field, not a file under `docs/`.
For a project outside software that has no repo, pick a sensible place and
say where. Your human partner's preferences override both.

**Spec Kit gate.** Before step 1, unless it already ran in this brainstorm, run `bash ../using-spec-kit/scripts/speckit-detect` as above. Exit 0: this section is not yours, even when the epic already exists — write nothing into it; read [references/spec-kit.md](references/spec-kit.md) and invoke superpowers:using-spec-kit.

1. **Store the spec** — create the epic, write the design and the acceptance criteria to their own fields, verify the round-trip, and create a feature bead per feature: read [references/beads.md](references/beads.md) and follow "Beads: Storing the Spec", every time — the writes are byte-sensitive. Don't commit yet.
2. **Field boundaries** — does the `design` repeat what another field holds — an `## Acceptance criteria` section duplicating `acceptance_criteria`, a summary duplicating the description? Delete the copy in `design` and re-run the round-trip check.
3. **Builder check** (for a project) — read [references/builder-check.md](references/builder-check.md), dispatch a fresh subagent with `builder-check-prompt.md` in this directory, filling in the domain and the epic id, and follow the reference for what comes back. Don't hand over the spec until the check is back.
4. **Commit the carrier** — read [references/beads.md](references/beads.md) and follow its "Commit".
5. **Hand it over for review** — with a short list of the calls you made:

   > "Spec stored in beads as epic `<epic-id>` — run `br show <epic-id>` to read it. Calls I made: … Please review it and let me know if you want any changes before we write the implementation plan."

   Wait for their approval. If they request changes, make them, re-run the round-trip check, and amend the carrier while it is unpublished.
6. **Transition** — invoke the skill your terminal state (below) names.

**Terminal states are size-bound.** A project: the ONLY skill you invoke after brainstorming is writing-plans — never frontend-design, mcp-builder, or any other implementation skill — unless your human partner has explicitly approved the judged plan skip, which is the one alternative; in a Spec Kit repo it is superpowers:using-spec-kit instead of writing-plans. A small change: writing-plans too, and no judged plan skip. After an opt-out: the minimal epic, built inline, then finishing-a-development-branch. A quick, clear task: done when it's done. A change you showed whole: the same, after their yes. A spike: what it taught you, back in the conversation.

**The judged plan skip.** A project's one alternative to writing-plans, which
you may propose at step 6; that is stop 3. Before you propose it, and again at each feature once it's approved, read
[references/judged-plan-skip.md](references/judged-plan-skip.md) and follow it.

## Visual Companion

A browser tab for mockups, side-by-side options, and clickable throwaway
prototypes. Before you offer it, read `visual-companion.md` in this
directory and follow its "Offering It".
