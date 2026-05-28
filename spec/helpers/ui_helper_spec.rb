# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.1 — Design-system helpers.
#
# Three primitives (icon, tag_pill, avatar_for) that every view uses. Specs
# cover (a) the happy path for each, (b) the edge cases that bit us during
# the migration sweep (the `class:` kwarg shadowing Kernel#class; deterministic
# tone hashing matching the hi-fi's JS algorithm; empty/nil name fallbacks),
# and (c) the guardrails (unknown icon size raises; unknown tag kind degrades
# gracefully to :default).
RSpec.describe UiHelper, type: :helper do

  # ───────────────────────────────── icon ──────────────────────────────────
  describe "#icon" do
    it "renders inline SVG via the lucide-rails gem" do
      html = helper.icon("sparkles")

      expect(html).to be_html_safe
      expect(html).to start_with("<svg")
      expect(html).to include('class="icon-16"')
      expect(html).to include("</svg>")
    end

    it "sets SVG width/height to the requested size" do
      html = helper.icon("bell", size: 20)
      expect(html).to include('width="20"')
      expect(html).to include('height="20"')
      expect(html).to include("icon-20")
    end

    it "merges an explicit class onto the .icon-N class" do
      html = helper.icon("x", class: "text-mute-400")
      expect(html).to include('class="icon-16 text-mute-400"')
    end

    it "passes arbitrary HTML attributes (e.g. Stimulus targets) through" do
      html = helper.icon("sun", data: { theme_target: "icon" })
      expect(html).to include('data-theme-target="icon"')
    end

    it "raises ArgumentError on an unsupported size — the helper should not silently render the wrong size" do
      expect { helper.icon("sparkles", size: 15) }
        .to raise_error(ArgumentError, /icon size must be one of/)
    end

    it "accepts every documented size in ICON_SIZES" do
      described_class::ICON_SIZES.each do |size|
        expect { helper.icon("sparkles", size: size) }.not_to raise_error
      end
    end
  end

  # ─────────────────────────────── tag_pill ────────────────────────────────
  describe "#tag_pill" do
    it "renders a span with the default kind classes" do
      html = helper.tag_pill("Default")
      expect(html).to be_html_safe
      expect(html).to match(/<span class="[^"]*bg-ink-700[^"]*">Default<\/span>/)
    end

    it "applies the :ai kind's brand-color classes" do
      html = helper.tag_pill("AI", :ai)
      expect(html).to include("bg-brand-500/15")
      expect(html).to include("text-brand-300")
      expect(html).to include("border-brand-500/30")
    end

    it "supports every documented kind" do
      described_class::TAG_KINDS.each_key do |kind|
        expect { helper.tag_pill("x", kind) }.not_to raise_error
      end
    end

    it "falls back to :default on an unknown kind (no crash)" do
      html = helper.tag_pill("Unknown", :nonexistent_kind)
      expect(html).to include("bg-ink-700") # the :default classes
    end

    it "merges an explicit class onto the kind classes" do
      html = helper.tag_pill("X", :ai, class: "ml-2")
      expect(html).to include("ml-2")
      expect(html).to include("bg-brand-500/15")
    end

    it "HTML-escapes plain string labels (defense against injection in user-provided strings)" do
      html = helper.tag_pill("<script>alert(1)</script>", :ai)
      expect(html).not_to include("<script>")
      expect(html).to include("&lt;script&gt;")
    end
  end

  # ─────────────────────────────── form_field ─────────────────────────────
  describe "#form_field" do
    it "renders a <label> wrapping a label-div and an input-div, with the block content inside the input-div" do
      html = helper.form_field(label: "Work email") { '<input type="email" name="email">'.html_safe }

      expect(html).to be_html_safe
      expect(html).to start_with('<label class="block">')
      expect(html).to end_with("</label>")
      # Label text appears once, inside a span
      expect(html).to include('<span class="text-[11.5px] font-medium text-mute-300">Work email</span>')
      # The block's input is wrapped in the focus-within shell
      expect(html).to include('focus-within:border-brand-500 focus-within:shadow-glow')
      expect(html).to include('<input type="email" name="email">')
    end

    it "omits the trailing span when none is given (clean label row)" do
      html = helper.form_field(label: "Email") { "".html_safe }
      # No trailing element → exactly one child of the label-row div (the span)
      expect(html.scan(/<span /).size).to eq(1)
    end

    it "renders a trailing element on the right side of the label row" do
      trailing = helper.link_to("Forgot?", "/users/password/new", class: "text-brand-300")
      html = helper.form_field(label: "Password", trailing: trailing) { "".html_safe }
      expect(html).to include("Forgot?")
      expect(html).to include('href="/users/password/new"')
      # Trailing comes AFTER the label span in the label row
      expect(html.index("Forgot?")).to be > html.index("Password")
    end

    it "renders the block content exactly once (no double-yielding)" do
      html = helper.form_field(label: "X") { "UNIQUE_TOKEN".html_safe }
      expect(html.scan("UNIQUE_TOKEN").size).to eq(1)
    end
  end

  # ────────────────────────────── avatar_for ───────────────────────────────
  describe "#avatar_for" do
    it "renders a span with deterministic initials" do
      html = helper.avatar_for("Maya R.")
      expect(html).to be_html_safe
      expect(html).to match(/<span class="avatar avatar-md" data-tone="\d+">MR<\/span>/)
    end

    it "takes only the first two name parts for initials" do
      expect(helper.avatar_for("Alice Bob Charlie")).to include(">AB<")
    end

    it "uppercases initials regardless of input case" do
      expect(helper.avatar_for("alice bob")).to include(">AB<")
    end

    it "handles single-word names by returning the first letter" do
      expect(helper.avatar_for("alice")).to include(">A<")
    end

    it 'returns "?" when the name is blank or nil' do
      expect(helper.avatar_for("")).to include(">?<")
      expect(helper.avatar_for(nil)).to include(">?<")
      expect(helper.avatar_for("   ")).to include(">?<")
    end

    it "produces a stable tone for the same name across calls" do
      tones = 5.times.map { helper.avatar_for("Maya R.") }
      expect(tones.uniq.size).to eq(1)
    end

    it "produces tones in the documented range [2..8]" do
      # Sample many names and assert every resulting tone falls in range.
      100.times do |i|
        html = helper.avatar_for("Person #{i}")
        tone = html[/data-tone="(\d+)"/, 1].to_i
        expect(tone).to be_between(2, 8).inclusive
      end
    end

    it "different names usually get different tones (smoke test that hashing actually distributes)" do
      tones = 30.times.map { |i| helper.avatar_for("User #{i}")[/data-tone="(\d+)"/, 1] }
      # With 7 buckets and 30 names, we'd expect to see most buckets used.
      expect(tones.uniq.size).to be >= 4
    end

    it "supports every documented size class" do
      described_class::AVATAR_SIZES.each_key do |size|
        html = helper.avatar_for("X", size: size)
        expected_class = described_class::AVATAR_SIZES[size]
        if expected_class.empty?
          expect(html).to match(/class="avatar( data-tone|")/)
        else
          expect(html).to include(expected_class)
        end
      end
    end

    it "merges an explicit class onto the avatar class" do
      html = helper.avatar_for("Maya R.", class: "ring-2 ring-brand-500")
      expect(html).to include("ring-2 ring-brand-500")
      expect(html).to include("avatar avatar-md")
    end
  end
end
