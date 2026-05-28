# Idempotent seeds — safe to run repeatedly in any environment.
#
# Run with:  bin/rails db:seed
# Docker:    docker compose exec web bin/rails db:seed

# -----------------------------------------------------------------------------
# Platform organization
# -----------------------------------------------------------------------------
# Every User row must belong to an Organization (FK NOT NULL). Super admins
# (platform staff) don't belong to a customer tenant, so we maintain a single
# system-owned "platform" org that holds them. Tenant scopes filter it out via
# Organization.tenants.

platform_org = Organization.find_or_create_by!(platform: true) do |org|
  org.name   = "SupportMind Platform"
  org.slug   = "platform"
  org.plan   = :enterprise
  org.status = :active
end

puts "✅ Platform organization: ##{platform_org.id} (#{platform_org.slug})"

# -----------------------------------------------------------------------------
# Phase 5.8 — backfill default escalation rules for orgs that pre-date
# the after_create callback. For brand-new orgs the callback already
# fires; this is purely for the "I had Acme/Globex before 5.8" case.
# Idempotent via EscalationRule.seed_defaults_for! → find_or_create_by!
# on (organization_id, trigger_type).
# -----------------------------------------------------------------------------
Organization.where(platform: false).find_each do |org|
  EscalationRule.seed_defaults_for!(org)
end
puts "✅ EscalationRule defaults backfilled for #{Organization.tenants.count} tenant org(s)"

# -----------------------------------------------------------------------------
# Phase 2 demo data
# -----------------------------------------------------------------------------
# For every non-platform org that has at least one User, seed a realistic
# mix of conversations + messages + tickets so the agent dashboard has
# something to show on first sign-in. Idempotent via a count check —
# re-running won't duplicate rows.

Organization.where(platform: false).find_each do |org|
  agent = org.users.first
  next unless agent
  next if Conversation.where(organization_id: org.id).any?

  puts "🌱 Seeding demo data for #{org.slug} (agent: #{agent.email})…"

  # ---- 1. Active conversation with a back-and-forth thread ----
  conv1 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "alice.morgan@example.com",
    name:         "Alice Morgan",
    metadata:     { "subject" => "Where's my order #1234?" }
  ).conversation

  MessageCreator.call(conversation: conv1, sender: conv1.customer,
                      body: "Hi! I placed order #1234 three days ago and the tracking still says \"label created.\" Can you check?")
  MessageCreator.call(conversation: conv1, sender: agent,
                      body: "Hi Alice — let me pull that up for you. One moment.")
  MessageCreator.call(conversation: conv1, sender: agent,
                      body: "I see the package is in transit and should arrive by Friday. Tracking should refresh within the hour.")
  MessageCreator.call(conversation: conv1, sender: conv1.customer,
                      body: "Oh perfect, thank you so much!")

  # ---- 2. New active conversation, no agent reply yet (triage queue) ----
  conv2 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "bob.chen@example.com",
    name:         "Bob Chen",
    metadata:     { "subject" => "Billing question on my Pro plan" }
  ).conversation
  MessageCreator.call(conversation: conv2, sender: conv2.customer,
                      body: "I was charged twice for my Pro subscription this month — once on the 1st and again on the 3rd. Can someone look at this?")

  # ---- 3. Conversation escalated to an URGENT ticket ----
  conv3 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "carol.davis@enterprise.com",
    name:         "Carol Davis",
    metadata:     { "subject" => "Production data export failing" }
  ).conversation
  MessageCreator.call(conversation: conv3, sender: conv3.customer,
                      body: "Our nightly data export to S3 has failed three nights in a row. This is blocking compliance reporting. Need this fixed ASAP.")
  MessageCreator.call(conversation: conv3, sender: agent,
                      body: "Carol — escalating this to engineering right now. Will keep you posted within the hour.")
  TicketEscalator.call(conversation: conv3, priority: :urgent,
                       reason: "Enterprise customer, blocking compliance reporting, multi-night incident")

  # ---- 4. Anonymous visitor + AI reply ----
  conv4 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    metadata:     { "subject" => "How do I export my data?" }
  ).conversation
  MessageCreator.call(conversation: conv4, sender: conv4.customer,
                      body: "Quick question — where do I find the data export option in settings?")
  MessageCreator.call(conversation: conv4, sender: nil,
                      body: "You can find the export option under Settings → Account → Data Export. It supports CSV and JSON formats.",
                      metadata: { "confidence" => 0.94 })

  # ---- 5. Snoozed conversation (waiting on customer info) ----
  conv5 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "dave.kim@startup.io",
    name:         "Dave Kim",
    metadata:     { "subject" => "API integration help" }
  ).conversation
  MessageCreator.call(conversation: conv5, sender: conv5.customer,
                      body: "I'm getting 401 errors from your API. Can you help debug?")
  MessageCreator.call(conversation: conv5, sender: agent,
                      body: "Sure — can you share the curl command you're running (with the token redacted)?")
  conv5.snooze!

  # ---- 6. Closed conversation + resolved ticket (gives us a "Resolved today" count) ----
  conv6 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "eve.wilson@example.com",
    name:         "Eve Wilson",
    metadata:     { "subject" => "Password reset issue" }
  ).conversation
  MessageCreator.call(conversation: conv6, sender: conv6.customer,
                      body: "Password reset email isn't arriving.")
  MessageCreator.call(conversation: conv6, sender: agent,
                      body: "Found it — the email was going to your spam folder. I've whitelisted our domain so future ones land in your inbox.")
  MessageCreator.call(conversation: conv6, sender: conv6.customer,
                      body: "Got it, thanks!")
  conv6.close!
  t6 = TicketEscalator.call(conversation: conv6, priority: :normal,
                            reason: "Customer-reported email deliverability issue").ticket
  t6.transition_to!(:in_progress)
  t6.transition_to!(:resolved)

  # ---- 7. In-progress ticket assigned to the agent ----
  conv7 = ConversationStarter.call(
    organization: org,
    visitor_uuid: SecureRandom.uuid,
    email:        "frank.lopez@bigco.com",
    name:         "Frank Lopez",
    metadata:     { "subject" => "Custom domain SSL not provisioning" }
  ).conversation
  MessageCreator.call(conversation: conv7, sender: conv7.customer,
                      body: "I added support.bigco.com 12 hours ago but SSL still shows as pending. CNAME is correctly pointing.")
  MessageCreator.call(conversation: conv7, sender: agent,
                      body: "Looking into this now — I can see the CNAME on our end. Will check with the certs team.")
  t7 = TicketEscalator.call(conversation: conv7, priority: :high,
                            reason: "Customer-blocking SSL provisioning issue").ticket
  t7.transition_to!(:in_progress)
  t7.assign_to!(agent)

  puts "   → 7 conversations + 3 tickets seeded for #{org.slug}"
end

puts ""
puts "Sign in and visit /conversations or /tickets to see the data."
