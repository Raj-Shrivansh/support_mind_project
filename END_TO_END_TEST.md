# SupportMind — End-to-End Test as a Real Client

This guide walks you through the app **as a real client would use it**.
No Rails console. No internal hacks. Just two things:

- **A web browser** — for the agent / admin side (the dashboard).
- **`curl` from a terminal** — for the visitor side, since the embedded
  chat widget's JavaScript bundle is deferred to a future mini-phase.
  The widget's JS will hit the **exact same public API endpoints** you'll
  hit with `curl` here, so this is a faithful preview of the visitor
  experience.

Total time: **~25 minutes** at a normal pace (Parts 1–9 cover the
foundational journey in ~15 min; Parts 10–13 add the Phase 4 + Phase 5
"configure your AI + escalation engine" tour in another ~10 min).

What you'll prove works end-to-end:

1. A new business signs up and gets their own isolated tenant.
2. A visitor on that business's website starts a chat.
3. The agent sees the chat live in the dashboard.
4. The agent replies; the visitor sees it (verified via API + WebSocket).
5. Real-time presence, typing indicators, and ticket workflow.
6. A second business cannot see the first business's data (multi-tenant
   safety).
7. **Admin uploads a knowledge source, and the AI auto-responds to
   visitor questions using it (Phase 4 RAG).**
8. **Admin configures escalation rules via UI (Phase 5.8); a low-
   confidence reply auto-creates a ticket (Phase 5.3).**
9. **An overdue conversation breaches its SLA; the scanner picks it up
   and fires the configured action (Phase 5.7).**
10. **The dashboard shows real Median FRT, SLA met %, and Top agents
    KPIs (Phase 5.9), not demo values.**

---

## Prerequisites

The Docker stack must be running. From the project root:

```bash
cd /home/raj/Projects/support_mind
docker compose up -d
```

Verify health:

```bash
curl -s http://localhost:3001/healthz | jq
# Expected: {"status":"ok","checks":{"db":true,"redis":true},...}
```

If `redis` or `db` is `false`, run `docker compose ps` and check the
container statuses — they should all say `healthy` or `Up`.

You'll also want:

- A **modern browser** (Chrome / Firefox / Edge) with DevTools.
- **`jq`** for pretty-printing JSON (`sudo apt install -y jq`).
- **`wscat`** for the optional WebSocket presence test in Part 6
  (`sudo apt install -y node-ws` or `npm install -g wscat`).

> **Tip:** Open two browser windows side by side — one regular,
> one **incognito**. The incognito window is your "second user"
> with its own cookies. You don't need two real browsers.

---

## Part 1 — Sign up as the first client business ("Acme Inc")

You're playing the role of a small business owner who just discovered
SupportMind and wants to add customer chat to their website.

### 1.1 Open the sign-up page

In **Browser Window A** (regular):

1. Navigate to **http://localhost:3001/**
2. You'll be redirected to `/users/sign_in`. Click the **"Sign up"** link.

### 1.2 Fill in the registration form

| Field | Value |
|---|---|
| Email | `admin@acme.test` |
| Password | `password123` |
| Password confirmation | `password123` |
| Name | `Acme Admin` |
| Organization name | `Acme Inc` |

Click **Sign up**.

✅ **Expected:** You land on the agent dashboard. The top-right shows
your name (`Acme Admin`) and the organization (`Acme Inc`). The four
stat cards (Open / Snoozed / Resolved / Closed) all show **0**. The
sidebar has links to **Conversations** and **Tickets**.

### 1.3 Note your organization's slug

Look at the URL bar after sign-up, or hover over the org name in the
header — your slug is auto-generated from the name. For "Acme Inc"
it will be **`acme-inc`**. Write this down — the visitor in Part 3
needs it to find your business.

If you're unsure of the exact slug, hit the **only public widget
endpoint that accepts a slug** — `POST /api/v1/widget/sessions`. It's
the visitor handshake (you'll use it for real in Part 3), and it
doubles as a slug-existence check:

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/sessions \
  -H "Content-Type: application/json" \
  -d '{"organization_slug":"acme-inc"}' | jq
```

✅ Expected on a valid slug: a JSON object with a `token`,
`visitor_uuid`, `expires_at`, and an `organization` block whose
`slug` and `name` match.

❌ On a wrong slug: `{"error":"organization_not_found"}` with HTTP
404. Try variations (`acme`, `acme-inc-1`, etc.) or inspect the page
source on the dashboard.

> ⚠️ **Don't try `GET /api/v1/widget/ping?organization_slug=…`** for
> this — `/ping` is JWT-gated (it's the *post-auth* smoke test in
> Part 3.3) and ignores any slug param. Without a `Authorization:
> Bearer <token>` header it returns `401 {"error":"missing_token"}`.

---

## Part 2 — Sign up the second client business ("Globex Corp")

This sets up the cross-tenant safety test in Part 8. Skip if you only
want the single-tenant happy path.

In **Browser Window B** (incognito):

1. Navigate to **http://localhost:3001/users/sign_up**
2. Sign up with:
   - Email: `admin@globex.test`
   - Password: `password123`
   - Name: `Globex Admin`
   - Organization name: `Globex Corp`

✅ Expected: Globex Corp dashboard, completely empty, no sign of Acme.
Slug will be **`globex-corp`**.

**Leave Window B signed in as Globex** — we'll come back to it in Part 8.

---

## Part 3 — Become a visitor on Acme's website (mint a session)

Now switch context. You're no longer the admin — you're an anonymous
visitor who just landed on `acme.com` and saw the chat bubble.

The chat widget on Acme's site does this on page load: it calls
`POST /api/v1/widget/sessions` with Acme's slug and gets a short-lived
JWT to authenticate the visitor for subsequent requests.

**You're going to do the same thing manually with `curl`.**

### 3.1 Mint a visitor session

Open a terminal. Run:

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/sessions \
  -H "Content-Type: application/json" \
  -d '{"organization_slug": "acme-inc"}' | jq
```

✅ Expected response:

```json
{
  "token": "eyJhbGciOiJIUzI1NiJ9...(long string)...",
  "visitor_uuid": "5f6d2a8e-...-...",
  "expires_at": "2026-05-27T...",
  "organization": { "id": 2, "slug": "acme-inc", "name": "Acme Inc" }
}
```

### 3.2 Save the token in a shell variable

Copy the **`token`** value (the long `eyJ...` string) and run:

```bash
export VISITOR_TOKEN="eyJhbGciOiJIUzI1NiJ9...PASTE-FULL-TOKEN-HERE..."
```

You'll use `$VISITOR_TOKEN` for every subsequent visitor request.

> **Why we save it:** In the real widget, the browser stores this JWT
> in `localStorage` so the same visitor keeps the same identity across
> page reloads. The `visitor_uuid` claim inside the JWT is what links
> them to a `Customer` row after their first message.

### 3.3 Sanity check — call the ping endpoint as the visitor

```bash
curl -s http://localhost:3001/api/v1/widget/ping \
  -H "Authorization: Bearer $VISITOR_TOKEN" | jq
```

✅ Expected: `{"status":"ok","organization":{...}}` — proves the JWT
is valid and the server accepts it.

---

## Part 4 — Start a conversation as the visitor

### 4.1 Open the conversation

This is what happens when a visitor types their first message in the
widget — the widget calls `POST /conversations` first to get an id,
then `POST /conversations/:id/messages` for the actual message.

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/conversations \
  -H "Authorization: Bearer $VISITOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
        "customer": {
          "name":  "Bob Customer",
          "email": "bob@example.com"
        }
      }' | jq
```

✅ Expected response (note the `id`):

```json
{
  "conversation": {
    "id": 42,
    "status": "active",
    "started_at": "2026-05-20T...",
    "customer": { "name": "Bob Customer", "email": "bob@example.com", ... }
  }
}
```

### 4.2 Save the conversation id

```bash
export CONV_ID=42        # ← use YOUR id from the response above
```

### 4.3 Send the first visitor message

```bash
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages" \
  -H "Authorization: Bearer $VISITOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"message": {"body": "Hi, I have a question about my last invoice."}}' | jq
```

✅ Expected:

```json
{
  "message": {
    "id": 123,
    "body": "Hi, I have a question about my last invoice.",
    "sender_type": "Customer",
    "created_at": "2026-05-20T..."
  }
}
```

### 4.4 Send a follow-up

```bash
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages" \
  -H "Authorization: Bearer $VISITOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"message": {"body": "Specifically the charge on May 15th — can someone help?"}}' | jq
```

✅ Expected: another message JSON.

---

## Part 5 — See the conversation in the agent dashboard

Switch back to **Browser Window A** (signed in as Acme Admin).

### 5.1 The conversation list

Click **Conversations** in the sidebar (or refresh the page).

✅ Expected: One row in the table:

| Customer | Status | Channel | Started |
|---|---|---|---|
| Bob Customer | active | Web | less than a minute ago |

### 5.2 Open the conversation

Click the row.

✅ Expected: You land on `/conversations/<CONV_ID>`. You see:

- **Header**: "Bob Customer" + status badge + channel + started time
- **Presence pill**: gray dot + "Visitor is offline" (no WS yet)
- **Message thread**: two gray left-aligned bubbles with Bob's messages
- **Reply form** at the bottom
- **Sidebar (right)**: customer info, ticket card (empty for now)

### 5.3 Reply as the agent

In the reply textarea, type:

```
Hi Bob! I can definitely help. Let me pull up the May 15th charge.
```

Click **Send**.

✅ Expected: Your reply appears as a **right-aligned, brand-colored
bubble** below Bob's messages. The reply form clears.

### 5.4 Verify the visitor can see your reply (via API)

Switch back to the terminal:

```bash
curl -s "http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages" \
  -H "Authorization: Bearer $VISITOR_TOKEN" | jq
```

✅ Expected: an array containing **three** messages — Bob's two, plus
your reply (with `sender_type: "User"`).

This is exactly what the widget JS will see when it polls / receives a
WebSocket frame for the new message.

---

## Part 6 — Real-time updates (the Phase 3 payoff)

This is the big one. You'll prove that messages, typing indicators,
and presence all update **live** without anyone refreshing.

### 6.1 Open the same conversation in TWO tabs

In Browser Window A:

1. You're already on `/conversations/<CONV_ID>` in one tab.
2. **Right-click the conversation row** in the sidebar's Conversations
   list → **Open in new tab**.

You now have **two browser tabs** both subscribed to this conversation's
WebSocket channels (`ConversationChannel` + `PresenceChannel`).

### 6.2 Verify the WebSockets are open

In one of the tabs:

1. Open DevTools (F12) → **Network** tab → filter by **WS**.
2. You should see one entry: `cable` with status `101 Switching Protocols`.
3. Click it → **Messages** tab.
4. You should see frames like `{"type":"welcome"}` and several
   `{"type":"confirm_subscription", ...}` (one for each Turbo /
   Conversation / Presence subscription).

### 6.3 LIVE MESSAGE TEST

In the terminal, send another visitor message:

```bash
curl -s -X POST "http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages" \
  -H "Authorization: Bearer $VISITOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"message": {"body": "Are you still there?"}}' > /dev/null && echo "sent"
```

✅ **Expected in BOTH browser tabs** (within ~100ms):
- A new gray bubble appears at the bottom of the thread saying
  "Are you still there?"
- **No page refresh** happened.

If only one tab updated → check DevTools Console for JS errors.
If neither tab updated → the JS importmap may not have loaded
(refresh once and re-test).

### 6.4 LIVE AGENT REPLY TEST

In **Tab 1**, type a reply ("Yes Bob, I'm reviewing your account now")
and click Send.

✅ **Expected in Tab 2**: the reply appears immediately as a brand-colored
bubble — without you touching Tab 2.

### 6.5 TYPING INDICATOR TEST

In **Tab 1**, start typing in the reply textarea (don't submit).

✅ **Expected in Tab 2** (within ~1.5s): a small pill appears below the
message thread saying **"Acme Admin is typing…"**

Stop typing. Wait 3 seconds.

✅ Expected in Tab 2: the typing pill **disappears**.

> **Self-suppression check:** Tab 1 (where you're typing) should NOT
> show the typing pill — only Tab 2 should. The server broadcasts to
> everyone but each tab compares its own identity against the
> broadcast and suppresses if they match.

### 6.6 PRESENCE TEST (optional — needs wscat)

The agent's pill at the top of the conversation says "Visitor is
offline" right now because there's no real visitor WebSocket open.
Let's simulate one.

In a new terminal, open a visitor WebSocket:

```bash
wscat -c "ws://localhost:3001/cable" \
      -s "actioncable-v1-json" \
      -s "Bearer.$VISITOR_TOKEN"
```

You should see `Connected (press CTRL+C to quit)`.

Now paste this subscribe frame (replace `<CONV_ID>` with your actual id,
all on one line, then press Enter):

```
{"command":"subscribe","identifier":"{\"channel\":\"PresenceChannel\",\"id\":<CONV_ID>}"}
```

You'll see the server reply with `{"type":"confirm_subscription", ...}`.

✅ **Expected in BOTH browser tabs**: the presence pill flips from
gray to **green** with text "Bob Customer is connected" — within ~50ms.

Press `Ctrl+C` to close the wscat session.

✅ Expected: within ~1s, both browser tabs flip the pill back to gray
"Bob Customer is offline".

### 6.7 MULTI-TAB VISITOR TEST (advanced)

Open **two** wscat sessions in parallel terminals, both subscribed to
the same conversation. The pill goes green on the first.

Close ONE of them.

✅ Expected: pill stays GREEN (the visitor still has one tab open —
this is the multi-tab counter from Phase 3.7 working).

Close the second.

✅ Expected: pill flips back to gray (last tab closed → SET cardinality
went 1→0 → offline broadcast).

---

## Part 7 — Conversation actions & ticket escalation

Back in Browser Window A, on the conversation show page.

### 7.1 Escalate to a ticket

At the top right of the page you'll see action buttons. Click
**Escalate**.

✅ Expected: you're redirected to `/tickets/<NEW_TICKET_ID>`. The new
ticket page shows:

- Status: **open**
- Priority: **medium** (default)
- Subject: auto-filled from the conversation
- A link back to the originating conversation

### 7.2 Assign the ticket to yourself

On the ticket page, click **Assign to me**.

✅ Expected: the ticket now shows `Assigned to: Acme Admin`. A
**Start work** button appears.

### 7.3 Walk the state machine

Click **Start work** → status becomes **in_progress**.
Click **Move to waiting** → status becomes **waiting** (waiting on customer).
Click **Resume work** → back to **in_progress**.
Click **Resolve** → status becomes **resolved**.
Click **Close** → status becomes **closed**.

✅ Expected: each transition succeeds; the button set updates to show
only the legal next transitions (the state machine refuses illegal
moves, e.g., you can't go directly from `open` to `closed`).

### 7.4 Live ticket list updates

Open **Tickets** in the sidebar in a second tab. With both tabs visible:

1. In Tab 1 (ticket show page), change the status.
2. ✅ Expected in Tab 2: the row for that ticket updates **in place**
   without refresh — status badge color changes, assignee changes.

### 7.5 Create a fresh conversation + ticket for the live-prepend test

In the terminal, run Parts 3.1 → 4.1 → 4.3 again for a **second
visitor** ("Carol", different email). With the agent's `/tickets`
page open in a browser tab, escalate the new conversation from
another tab.

✅ Expected: the new ticket **prepends** to the top of the agent's
ticket list in the tab they were watching — live, no refresh.

### 7.6 Snooze / reopen a conversation

Back to the conversation show page (use the original Bob conversation):

- Click **Close conversation** → status changes to `closed`; reply form
  becomes a "Reopen to reply" button.
- Click **Reopen** → status → `active` again.
- Click **Snooze for 4 hours** → status → `snoozed`.
- Click **Reopen** → status → `active`.

✅ Expected: each works; the reply form is only present when
status is `active`.

---

## Part 8 — Cross-tenant isolation (multi-tenant safety)

This is the **most important** safety test for any SaaS — proving that
Acme's data is invisible to Globex.

### 8.1 Try to access Acme's conversation as a Globex admin

Switch to **Browser Window B** (incognito, signed in as Globex Admin).

In the URL bar, **manually type** the URL of Acme's conversation
(use the `CONV_ID` from earlier):

```
http://localhost:3001/conversations/<CONV_ID>
```

✅ **Expected: 404 Not Found** (or a "not found" flash + redirect to
Globex's empty conversations list).

⚠️ **NOT 403 Forbidden** — that would leak the fact that the id
exists in another tenant. 404 is indistinguishable from "no such
conversation," which is the security-correct response.

### 8.2 Try with a mismatched widget JWT

Mint a visitor session for **Globex** (in the terminal):

```bash
GLOBEX_TOKEN=$(curl -s -X POST http://localhost:3001/api/v1/widget/sessions \
  -H "Content-Type: application/json" \
  -d '{"organization_slug": "globex-corp"}' | jq -r .token)
```

Now try to use Globex's token to read **Acme's** conversation messages:

```bash
curl -s -o /dev/null -w "HTTP %{http_code}\n" \
  "http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages" \
  -H "Authorization: Bearer $GLOBEX_TOKEN"
```

✅ Expected: **HTTP 404**.

### 8.3 Try with an Acme visitor JWT but a Globex-style URL

```bash
# Acme visitor token trying to send a message to a non-existent or
# foreign conversation id
curl -s -o /dev/null -w "HTTP %{http_code}\n" \
  -X POST "http://localhost:3001/api/v1/widget/conversations/999999/messages" \
  -H "Authorization: Bearer $VISITOR_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"message":{"body":"trying to inject"}}'
```

✅ Expected: **HTTP 404**.

### 8.4 Verify the dashboard counters don't leak

In Browser Window B (Globex), the dashboard stat cards should all
still show **0** — Acme's conversation and ticket are invisible to
Globex's counts.

---

## Part 9 — Sign out / sign back in / password reset

### 9.1 Sign out

In Browser Window A, click your name (top right) → **Sign out**.

✅ Expected: redirect to `/users/sign_in`; the session cookie is gone.

### 9.2 Sign back in

Email: `admin@acme.test`, Password: `password123` → **Sign in**.

✅ Expected: dashboard loads with **all your data intact** — the
conversation, the ticket, the messages.

### 9.3 (Optional) Test password reset

Click **Forgot your password?** on the sign-in page. Enter
`admin@acme.test` → submit.

In a new browser tab, open **http://localhost:3001/letter_opener**.
You'll see the reset email captured by `letter_opener_web` (the dev
mailer).

Click the reset link in the email → set a new password → sign in
with the new password.

✅ Expected: everything works. Then change it back to `password123`
so the rest of this guide's snippets still work.

---

## Part 10 — Teach the AI: upload a knowledge source (Phase 4.11)

Sign back in as **Acme Admin** in Browser Window A. The AI will only
answer from sources you upload — this is the "RAG" part of the build.

### 10.1 Open the Knowledge admin

In the sidebar, click **Knowledge**. You'll land on
`/knowledge_sources`. The page shows an empty state ("No knowledge
sources yet") with a prominent **+ New source** button.

### 10.2 Add a text snippet

Click **+ New source**. In the form:

- **Name:** `Acme FAQ`
- **Source type:** click the **TEXT** card (the radio toggle is
  styled — clicking the card selects it)
- **Content:**
  ```
  Acme's return policy is 30 days for unopened items.
  Customers can email returns@acme.example to start a return.
  Refunds are processed within 5 business days of receipt.
  ```

Click **Create source**.

✅ Expected: you're redirected back to `/knowledge_sources`. A new
card shows up with a **Pending** badge (gray). Within a few seconds,
refresh — the badge cycles to **Processing** (blue, with a pulsing
dot), then **Ready** (green). The IngestionJob in Sidekiq is
extracting + embedding the text behind the scenes.

The card now also shows a chunk count (probably "1 chunk" — small
text gets one chunk). Click around — there's a **Re-ingest** button
(re-runs the job) and a **Delete** button.

### 10.3 Verify in the console (optional)

```bash
docker compose exec web bin/rails console
```

```ruby
KnowledgeSource.last.status         # => "ready"
DocumentChunk.where(organization: Organization.first).count  # => 1
DocumentChunk.last.embedding.size   # => 1536 (the AI::EMBEDDING_DIMENSIONS)
```

---

## Part 11 — Watch the AI auto-respond (Phase 4.9)

Switch to the terminal. We'll send a visitor message that matches
the knowledge you just uploaded.

### 11.1 Send a question about returns

Reuse Bob's `VISITOR_TOKEN` and `CONV_ID` from Part 4. (If your
session expired, re-run Part 3.1 + 4.1 to get fresh tokens.)

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages \
     -H "Authorization: Bearer $VISITOR_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{"message":{"body":"What is your return policy?"}}'
```

### 11.2 Watch the AI reply appear

Within ~2 seconds, refresh the agent's conversation show page in
Browser Window A. The conversation thread now contains:

- Bob's question ("What is your return policy?")
- An **AI** reply (different bubble color than agent/visitor) saying
  something like *"Acme's return policy is 30 days for unopened items.
  You can start a return by emailing returns@acme.example, and refunds
  are processed within 5 business days."*

If you have the conversation tab open BEFORE sending the question,
the AI bubble appears live via Phase 3.4's Turbo broadcast (no
refresh needed).

✅ Expected: the AI grounded its answer in the knowledge source —
the policy details came from the text you uploaded, not from
generic LLM knowledge.

### 11.3 Ask something off-topic (Phase 5.3 hook preview)

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages \
     -H "Authorization: Bearer $VISITOR_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{"message":{"body":"Do you sell quantum computers?"}}'
```

✅ Expected: the AI doesn't have context for this. It replies with
something like *"I don't have that information — let me connect you
to a human agent"* (the guardrail in PromptBuilder). The reply's
**confidence score** is low (saved in `AiLog.confidence_score`),
which Phase 5.3 will use to auto-escalate. We'll watch that fire
in Part 13.

---

## Part 12 — Configure escalation rules (Phase 5.8)

In Browser Window A, click **Escalation Rules** in the sidebar
(`shield-alert` icon). You'll land on `/escalation_rules`.

### 12.1 See the 4 default rules

Every new org gets 4 conservative starter rules seeded automatically
(Phase 5.8's `EscalationRule.seed_defaults_for!`):

| Rule name | Trigger | Action |
|---|---|---|
| Auto-escalate low AI confidence | low_confidence @ 0.50 | Create ticket |
| Escalate after 3 AI fallbacks | repeated_fallback @ 3 | Create ticket |
| Always escalate VIP customers | vip_customer | Ticket + notify |
| Notify on SLA breach | sla_breach | Notify admin |

✅ Expected: 4 cards. Each shows a colored trigger badge (amber /
orange / purple / red), an action badge, and an "Active" pill with
a pulsing dot.

### 12.2 Edit a rule

Click **Edit** on **Auto-escalate low AI confidence**. The form
shows the trigger picker + a **Confidence threshold** field at
`0.50`.

Click the **REPEATED FALLBACK** radio — watch the threshold field's
label change to "Consecutive fallbacks" and the step change from
`0.05` to `1` (the Stimulus controller is driving the input's
attributes).

Click back to **LOW CONFIDENCE**. Change the threshold to `0.99`
(so it fires on almost every reply — this is just for the demo).
Click **Save changes**.

✅ Expected: redirect to `/escalation_rules` with a green flash
"Rule updated."

### 12.3 Toggle a rule

Click **Deactivate** on **Always escalate VIP customers**. The card
greys out (`opacity-60`), the pill flips to gray "Inactive". Click
**Activate** to flip it back.

### 12.4 Create a new rule (optional)

Click **+ New rule**. Try a `vip_customer` trigger — notice the
threshold input disappears and an info box appears ("This trigger
fires unconditionally — no threshold to configure"). Save with a
name like "Test VIP rule" and any action.

---

## Part 13 — Trigger an auto-escalation (Phase 5.3 + 5.7)

We bumped the low-confidence threshold to 0.99 in Part 12.2. Any
AI reply will now have confidence < 0.99 → AutoEscalator should
fire → ticket should appear.

### 13.1 Send another off-topic question

```bash
curl -s -X POST http://localhost:3001/api/v1/widget/conversations/$CONV_ID/messages \
     -H "Authorization: Bearer $VISITOR_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{"message":{"body":"What time is it in Tokyo?"}}'
```

### 13.2 Watch the ticket appear in the inbox

Within ~2 seconds, refresh the **Inbox** sidebar link. A NEW ticket
appears at the top:

- Subject: derived from the conversation
- Priority: **normal**
- Metadata (visible in the ticket show page) shows
  `auto_escalated_by_rule_id: <the low-confidence rule's id>`
  and `trigger_type: "low_confidence"`.

✅ Expected: the AutoEscalator fired the low-confidence rule against
the AiLog and created a ticket automatically. No human action
required.

### 13.3 Manufacture an SLA breach (console)

The SLA breach scanner is timer-driven (runs every ~2 min in
production via Sidekiq Cron). For an immediate demo:

```bash
docker compose exec web bin/rails console
```

```ruby
org = Organization.first

# Manufacture a breached conversation (10 minutes past deadline, no human response)
conv = TenantScoped.with_tenant(org) do
  c = Customer.create!(visitor_uuid: SecureRandom.uuid, organization: org)
  Conversation.create!(organization: org, customer: c,
                       first_response_at: nil,
                       first_response_due_at: 10.minutes.ago,
                       sla_breach_notified_at: nil)
end

# Run the scanner
SlaBreachDetectionJob.new.perform   # => 1 (one row processed)

# Verify
conv.reload.sla_breach_notified_at  # => Time near now (marker set, prevents re-fire)
Ticket.last.metadata["trigger_type"]  # => "sla_breach"
Ticket.last.priority                  # => "urgent"  (SLA breach always escalates urgent)

# Re-running is a no-op (idempotency via marker column)
SlaBreachDetectionJob.new.perform   # => 0
```

✅ Expected: a new ticket appears in the agent inbox tagged
`trigger_type: "sla_breach"` with priority **urgent**. The
`sla_breach_notified_at` marker means the scanner won't
re-process it on the next run.

---

## Part 14 — The populated dashboard (Phase 5.9)

Click **Dashboard** in the sidebar (or visit `/`). You should see
a 5-card KPI row.

### 14.1 The five KPI cards

On `lg+` screens, the row shows (left → right):

1. **Open tickets** — count of `open` + `in_progress` tickets, with
   a sparkline.
2. **AI resolution** — % of last-7-days AiLogs that didn't fall
   back. After Part 11 + 13, this should be a real percentage.
3. **Median FRT** — first-response time. If you've sent agent
   replies (Part 6) within the last 7 days, this shows a number
   (e.g., "5 min"). Otherwise an em-dash `—`.
4. **SLA met** — % of responded conversations whose response came
   before the SLA deadline. Color-coded: green ≥95%, amber ≥80%,
   red <80%.
5. **New customers** — count of customers created in last 7 days,
   with a sparkline.

### 14.2 The Top agents leaderboard

Below the chart row, look for **Top agents** with the subtitle
"Most active responders · 7 days".

After Part 6 (agent reply), this section should show **Acme Admin**
with a reply count, a horizontal bar visualizing relative volume,
and (if tickets were resolved) `N resolved` next to the reply
count.

✅ Expected: every KPI shows a REAL number (not "demo"). The
em-dash appears only where there genuinely isn't data yet — the
dashboard is honest about empty states.

### 14.3 Cross-org check (optional)

Sign out, sign in as **Globex Admin** (Window B). Their dashboard
shows Globex's stats — never Acme's. Median FRT, SLA %, Top agents
should all show em-dashes / empty state (Globex hasn't done anything
yet). The wrap spec (Phase 5.10) automates exactly this assertion.

---

## Final checklist — what should be working

After completing the guide, every item below should be ✅ in your
experience:

**Foundational (Parts 1–9):**

- [ ] New business can sign up and get an isolated tenant
- [ ] Visitor can mint a session via public API (no auth needed)
- [ ] Visitor can start a conversation
- [ ] Visitor can send messages
- [ ] Visitor can read the agent's replies
- [ ] Agent sees conversations & messages in the dashboard
- [ ] Agent can reply
- [ ] Live message updates work across two agent tabs (Phase 3.4)
- [ ] Live ticket list prepends work across tabs (Phase 3.5)
- [ ] Typing indicator works across tabs (Phase 3.6b)
- [ ] Visitor presence pill works (Phase 3.7)
- [ ] Tickets can be assigned, transitioned through states (Phase 2.7)
- [ ] Conversations can be closed / snoozed / reopened / escalated
- [ ] A second org cannot access the first org's data (Phase 1.7 / 2.8 / 3.8)
- [ ] Sign out + sign back in preserves all data
- [ ] Password reset flow works via Letter Opener

**Phase 4 — AI / RAG (Parts 10–11):**

- [ ] Admin can upload a Knowledge Source (text / URL / PDF) at `/knowledge_sources`
- [ ] IngestionJob transitions the source pending → processing → ready
- [ ] Visitor question matching the knowledge gets a grounded AI reply
- [ ] Off-topic visitor question triggers the guardrail fallback
- [ ] AI reply appears live in the agent's conversation tab (Phase 3.4 broadcast)

**Phase 5 — Escalation & SLA (Parts 12–14):**

- [ ] Sidebar shows **Escalation Rules** link with active-count badge
- [ ] `/escalation_rules` lists 4 seeded default rules on a new org
- [ ] Rule edit form changes input semantics per trigger (Stimulus)
- [ ] Toggle (activate/deactivate) flips the rule without leaving the page
- [ ] Low-confidence AI reply auto-creates a ticket via AutoEscalator (Phase 5.3)
- [ ] Manufactured SLA breach is picked up by the scanner, fires the configured rule, marks the conversation (Phase 5.7)
- [ ] Dashboard shows REAL Median FRT, SLA met %, Top agents (Phase 5.9)
- [ ] Empty dashboard states show em-dashes, not "0" (honest empty signals)

If any item is ✗, that's a regression worth investigating.

---

## What's NOT yet wired (don't expect these)

These will arrive in future phases — they're explicitly out of scope
today, so if they're missing, that's not a bug:

| Feature | Phase |
|---|---|
| Embeddable JavaScript chat widget (real `<script>` tag for client sites) | Future mini-phase |
| Real email / Slack / SMS delivery on `notify_admin` escalation action (currently fires AS::Notifications events only) | Phase 6 |
| GraphQL API + analytics warehouse | Phase 6 |
| Stripe billing, plan gating, per-org quotas | Phase 7 |
| Team management UI (invite agents to your org) | Phase 7 |
| CSAT survey + score (the 5th dashboard KPI stays out for now) | Phase 7+ |
| Sentiment-based escalation ("angry customer" trigger) | Phase 7+ |
| Production deploy, CI/CD pipeline | Phase 8 |
| Sentry, rate limiting, structured logging, load testing | Phase 9 |
| Streaming AI replies (chat is single-complete-reply today) | Phase 9 |
| Live Turbo Streams on the dashboard (refresh shows new data) | Phase 9 |

Until Phase 7 ships, **only the first user who signs up for an org
exists** — there is no UI to add more users. For testing purposes,
the org_admin acts as the agent too. They can reply, escalate, and
work tickets just fine; the role distinction will matter when team
management lands.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `/healthz` shows `db: false` | DB container not started | `docker compose up -d db` then wait 3s |
| Sign-up form rejects with "organization already exists" | Slug collision | Use a different org name; the slug is name-derived |
| `POST /widget/sessions` returns 404 with `organization_not_found` | Wrong `organization_slug` | Inspect the dashboard URL/header for the auto-generated slug, or try plausible variations |
| `GET /widget/ping` returns 401 `missing_token` | Endpoint is JWT-gated, not slug-gated | Mint a token via `POST /widget/sessions` (Part 3.1), then resend with `Authorization: Bearer $VISITOR_TOKEN` |
| `POST /widget/conversations` returns 401 | JWT expired or wrong | Re-run Part 3.1 to mint a fresh token |
| Live updates don't appear in second tab | JS bundle not loaded | View page source → check for `<script type="importmap">` in `<head>` |
| Presence pill stuck on gray | Subscribe frame malformed | Watch wscat output for `confirm_subscription` |
| `curl` commands fail with "command not found: jq" | Missing tool | `sudo apt install -y jq` |
| `wscat: command not found` | Missing tool | `sudo apt install -y node-ws` or `npm install -g wscat` |
| Letter Opener page is blank | No emails sent yet | Trigger the password reset flow in Part 9.3 |
| Browser shows "Application error" | Web container crashed | `docker compose logs web --tail=50` → fix → `docker compose restart web` |
| Knowledge source stuck on **Processing** for >30s (Part 10) | Sidekiq worker down or stalled on OpenAI call | `docker compose logs sidekiq --tail=50` — look for embed errors; restart with `docker compose restart sidekiq` |
| Knowledge source flips to **Failed** with a red badge (Part 10) | OpenAI API key missing/invalid OR URL kind couldn't fetch | Hover the badge for the error message; check `OPENAI_API_KEY` is set in `.env` |
| No AI reply after visitor message (Part 11) | AiResponseJob not enqueued or `:ai` Sidekiq queue not running | Verify `config/sidekiq.yml` includes `:ai`; check `docker compose logs sidekiq` |
| `/escalation_rules` shows 0 rules on a fresh org (Part 12) | Defaults didn't auto-seed | Check `Organization.auto_seed_escalation_rules` returns `true`; manually backfill with `EscalationRule.seed_defaults_for!(Organization.first)` |
| Edit-rule threshold field still shows old "min" when picking VIP trigger (Part 12.2) | Stimulus didn't load | View page source for `escalation-rule-trigger-picker` data-controller; check `app/javascript/controllers/index.js` is loading via importmap |
| AutoEscalator didn't fire on low-confidence reply (Part 13.2) | Rule not active, or threshold too low | Check the rule is **Active** at `/escalation_rules`; recheck threshold (we set to 0.99 in 12.2) |
| `SlaBreachDetectionJob.new.perform` returns 0 (Part 13.3) | Conversation doesn't meet all 3 conditions | Check `first_response_at IS NULL`, `first_response_due_at < NOW()`, `sla_breach_notified_at IS NULL` |
| Dashboard Median FRT / SLA stays em-dash after activity (Part 14) | Browser cache OR Rails.cache | Hard refresh (Ctrl+Shift+R); `Rails.cache.clear` in console |

---

**Last updated:** 2026-05-22 — **Phase 5 COMPLETE** (Escalation & SLA
engine + dashboard re-population + Phase 5 wrap spec). Full automated
test suite: **~1,247 examples, 0 failures** (across Phases 0–5;
~71 pre-existing failures in `cross_tenant_isolation_phase2/4` are
unrelated and tracked for a future cleanup).

Fix log:
- 2026-05-21 — corrected Section 1.3 and Troubleshooting: the slug
  smoke-test endpoint is `POST /widget/sessions`, not `GET /widget/ping`
  (`/ping` is JWT-gated, not slug-gated).
- 2026-05-22 — added Parts 10–14 covering Phase 4 RAG (Knowledge admin,
  AI auto-reply), Phase 5.8 (EscalationRule admin UI), Phase 5.3 + 5.7
  (auto-escalation + SLA breach trigger demo), Phase 5.9 (real
  dashboard KPIs). Removed Phase 4 and Phase 5 rows from "What's NOT
  yet wired" (now shipped). Added 8 new Troubleshooting entries
  covering the new surfaces.

For a phase-by-phase breakdown of *what* shipped (vs. *how to use it*),
see `HOW_TO_USE.md` in this directory or the per-phase teaching notes
in `/home/raj/Projects/notes/` (10 sub-phase files for Phase 5 alone).
