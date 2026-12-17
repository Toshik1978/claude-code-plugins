# Your First Message

Part of superpowers:brainstorming. Read after you've looked (SKILL.md's "Look
Before You Ask") and before you send your first message. Whether the
message ends at the question or goes on to your own design is SKILL.md's "Your
First Message"; how to write that design is at the end of this page.

Move the work forward, with one of these:

- **They've already said what they want** (a spec, a plan, a detailed
  request): aim for about 200 words for the whole message. Echo their
  request back in your own words, so they can see whether you've got its
  shape: what they want, who it's for, and why, as far as they've said.
  Add what you found that bears on it: how the relevant parts work today
  and what the change would touch. Give each finding as what it means
  for what they asked; name each part the way their message does. If
  their message used the code's own terms (a file, a function, a
  command, a ticket), where the finding comes from (the file and the
  function or setting) goes after it in parentheses. If their message
  has none, name the part as they'd see it (the login page, the list of
  books), with no file or code names. If you found something they may not
  have considered that would change what they're asking for or how it
  has to be built, like a constraint, a conflict, or a cheaper path, say
  so plainly. If it means their request can't do what they want it for,
  that's your question. If it's a limit of what they asked for, or a way
  it could go further, it's a note: one line, and their scope stands.
  How to build it comes later, once you understand what they
  want (see "Lay out the approaches" in SKILL.md). End with one line inviting
  corrections. Then, if they haven't told you why they want it and the
  request and the project make it plain, say what you take it to be for
  in a line that starts "I think", as your reading they can correct. If
  you can't tell from either, ask: one question in their own terms about
  the part you can't see from where you are. Once the why is on the
  table, theirs or your reading, and their request
  and the project leave open something whose answer would change what
  gets built, ask about the one that would change it most; when its
  choices can be named, sketch each concretely, with what it trades off
  and which you'd pick. If nothing like that is open, there's one
  sensible way: end with the short design itself (the approach, a line on
  why the others don't fit, and the design in a few lines) and ask them
  to approve it. Their approval covers the approach and the design:
  write the short design doc into the epic as approved ("A Project" in
  SKILL.md, without handing it over for review again) and go on to the plan.
  Specs are often incomplete, so confirm before you build on one.
- **They haven't:** if there's a project to read, what you find usually
  turns a loose request into specific decisions: say what you found and
  carry on as above. When what's unsettled is something only they know,
  like who gets a say or who it's for, ask for the one or two facts
  your design turns on, by name and in their own terms. Say why you're
  asking: what the answer would change about what you build. For "a website for
  my bakery": "If it's mostly for people deciding whether to stop by,
  I'd lead with hours and what's in the case today; taking orders is a
  different site. What do you want someone to do when they land on it?"

## Ending with your own design

Only when their message didn't ask for brainstorming. After your question,
end with "If I were designing this myself, I would..." then the design as
they'd meet it: what they'd see and do (the page, the command, the email)
and the rules that matter, in up to 200-300 words on top of the rest of the
message. If they've talked about how it gets made, include your calls on
that; otherwise leave the how out. Then "If that sounds right, say so and
I'll run with it."
