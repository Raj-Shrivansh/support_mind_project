# frozen_string_literal: true

# Phase 4.5.1 — Design-system view helpers.
#
# Three primitives that show up on every screen of the hi-fi
# (/home/raj/Projects/hifi/) and that we'd otherwise hand-write hundreds
# of times in ERB:
#
#   icon(name, size:, class:, **attrs) — inline Lucide SVG
#   tag_pill(label, kind = :default, **attrs) — coloured status pill
#   avatar_for(name, size: :md, **attrs) — initials avatar with deterministic tone
#
# All three return ActiveSupport::SafeBuffer (HTML-safe). All three accept
# arbitrary HTML attributes (`data-*`, `aria-*`, `id`, etc.) so callers can
# stitch them into Stimulus targets, ARIA wiring, or test selectors without
# the helper having to know about every attribute up front.
#
# Design tokens (colors, fonts, the `.icon-N` sizing classes) live in
# `app/assets/tailwind/application.css`. This helper is the Ruby-side
# DSL that turns those tokens into reusable markup.
module UiHelper
  # ── Lucide icon ──────────────────────────────────────────────────────────
  #
  # Wraps `RailsLucideIcons::ViewHelpers#lucide_icon` (added by the
  # `rails_lucide_icons` gem) with a sensible default size class and our
  # convention for icon naming.
  #
  # Examples:
  #   icon "sparkles"                       # 16×16, no extra classes
  #   icon "bell", size: 20                 # 20×20 (uses .icon-20 from CSS)
  #   icon "x", class: "text-mute-400"      # 16×16 with extra Tailwind classes
  #   icon "sun", data: { theme_target: "icon" }  # Stimulus target attached
  #
  # The `size` arg is restricted to the sizes we have CSS classes for
  # (12/14/16/18/20/24). Anything else raises ArgumentError so we don't
  # silently render an icon that ignores the Tailwind-defined sizing.
  #
  # `name` is whitelisted against Lucide's catalog by the gem itself —
  # unknown names raise at render time, not silently render empty.
  ICON_SIZES = [ 12, 14, 16, 18, 20, 24 ].freeze

  def icon(name, size: 16, class: nil, **html_attrs)
    unless ICON_SIZES.include?(size)
      raise ArgumentError, "icon size must be one of #{ICON_SIZES.inspect}, got #{size.inspect}"
    end

    # The `class:` kwarg shadows Kernel#class — pull it out via binding.
    extra_class = binding.local_variable_get(:class)
    klass       = [ "icon-#{size}", extra_class ].compact.join(" ")

    # Pass `size:` through to lucide-rails so it sets the SVG's `width` and
    # `height` attributes directly (more reliable than CSS sizing for SVGs).
    # We still tag with the `.icon-N` class for any descendant-selector CSS
    # and for test/selector targeting.
    lucide_icon(name.to_s, size: size, class: klass, **html_attrs)
  end

  # ── Status pill ──────────────────────────────────────────────────────────
  #
  # The coloured tag/badge from the hi-fi (SM.tag in app.js). Eight kinds
  # mapped to Tailwind class strings; unknown kinds fall back to :default
  # so a typo never crashes a view.
  #
  # Examples:
  #   tag_pill "AI", :ai                    # indigo
  #   tag_pill "Resolved", :ok              # emerald
  #   tag_pill "SLA 2m", :danger            # rose
  #   tag_pill safe_join([icon("sparkles", size: 12), " AI"]), :ai
  #
  # The label is HTML-escaped unless it's already html_safe — so callers
  # can pass plain strings safely, OR safe_join an icon + text together.
  TAG_KINDS = {
    default: "bg-ink-700 text-mute-200 border-ink-600",
    ai:      "bg-brand-500/15 text-brand-300 border-brand-500/30",
    cyan:    "bg-cy-500/15 text-cy-400 border-cy-500/30",
    ok:      "bg-em-500/15 text-em-400 border-em-500/30",
    warn:    "bg-am-500/15 text-am-400 border-am-500/30",
    danger:  "bg-rs-500/15 text-rs-400 border-rs-500/30",
    ghost:   "bg-transparent text-mute-300 border-ink-700"
  }.freeze

  def tag_pill(label, kind = :default, **html_attrs)
    classes = [
      "inline-flex items-center gap-1 px-1.5 py-0.5",
      "rounded-md text-[11px] font-medium border",
      TAG_KINDS.fetch(kind.to_sym, TAG_KINDS[:default]),
      html_attrs.delete(:class)
    ].compact.join(" ")

    content_tag(:span, label, class: classes, **html_attrs)
  end

  # ── Form field shell (Phase 4.5.3) ──────────────────────────────────────
  #
  # The labeled-input wrapper used on every auth page (sign-in, sign-up,
  # forgot password, reset password). Yields a block where the caller
  # provides the actual `<input>` — that way Rails form helpers
  # (`f.email_field`, `f.password_field`, etc.) work naturally.
  #
  # Example (sign-in email field):
  #
  #   <%= form_field label: "Work email" do %>
  #     <%= f.email_field :email, autofocus: true,
  #           class: "flex-1 bg-transparent outline-none text-[13.5px] text-mute-100 placeholder:text-mute-500",
  #           placeholder: "you@acme.com" %>
  #   <% end %>
  #
  # Example with trailing helper text/link (sign-in password field):
  #
  #   <%= form_field label: "Password",
  #         trailing: link_to("Forgot?", new_user_password_path, class: "text-[11.5px] text-brand-300 hover:underline") do %>
  #     <%= f.password_field :password, ... %>
  #   <% end %>
  #
  # The wrapping `<div>` gets `focus-within:border-brand-500` so the whole
  # field "lights up" when the input is focused — matches the hi-fi.
  def form_field(label:, trailing: nil, &block)
    field_label = content_tag(:div, class: "flex items-center justify-between mb-1.5") do
      safe_join([
        content_tag(:span, label, class: "text-[11.5px] font-medium text-mute-300"),
        trailing
      ].compact)
    end

    field_input = content_tag(
      :div,
      capture(&block),
      class: "flex items-center gap-2 h-10 px-3 rounded-lg bg-ink-800 border border-ink-700 " \
             "focus-within:border-brand-500 focus-within:shadow-glow transition-all"
    )

    content_tag(:label, safe_join([ field_label, field_input ]), class: "block")
  end

  # ── Avatar ───────────────────────────────────────────────────────────────
  #
  # Renders a circular avatar with initials and a deterministic colour tone.
  # Tone is derived from a string hash of `name` so the same user always
  # gets the same gradient — important for visual recognition across pages
  # without storing a colour preference on User.
  #
  # Examples:
  #   avatar_for "Maya R."                  # md size (28×28)
  #   avatar_for current_user.full_name, size: :lg
  #   avatar_for "Visitor", size: :sm, class: "ring-2 ring-brand-500"
  #
  # Sizes match the `.avatar-*` classes in application.css:
  #   :sm (22×22) · :md (28×28, default) · :lg (36×36) · :base (24×24)
  AVATAR_SIZES = { base: "", sm: "avatar-sm", md: "avatar-md", lg: "avatar-lg" }.freeze

  # 7 tone variants from the CSS (data-tone="2"…"8"). Tone 1 is the
  # default gradient declared on `.avatar` itself, so we skip it here
  # and hash into 2..8 for variety.
  AVATAR_TONE_COUNT = 7

  def avatar_for(name, size: :md, **html_attrs)
    initials = avatar_initials(name)
    tone     = avatar_tone(name)
    klass    = [
      "avatar",
      AVATAR_SIZES.fetch(size.to_sym, AVATAR_SIZES[:md]),
      html_attrs.delete(:class)
    ].compact.reject(&:empty?).join(" ")

    content_tag(:span, initials, class: klass, data: { tone: tone }, **html_attrs)
  end

  private

  # "Maya R." → "MR", "alice" → "A", "" → "?"
  # Whitespace-split, max 2 letters, uppercased. Never returns empty.
  def avatar_initials(name)
    parts = name.to_s.split(/\s+/).reject(&:empty?)
    return "?" if parts.empty?

    parts.first(2).map { |p| p[0] }.join.upcase
  end

  # Stable bucket 2..8 derived from name. Matches the hi-fi's JS hash
  # (sum of char codes × 31) so the same name gets the same tone across
  # both the mockup and the Rails app.
  def avatar_tone(name)
    hash = name.to_s.each_char.reduce(0) { |acc, c| ((acc * 31) + c.ord) & 0xFFFFFFFF }
    (hash % AVATAR_TONE_COUNT) + 2
  end
end
