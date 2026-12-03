# renewal-reasons-32093.bash: the sentences the API sends when an early renewal does not
# complete (#32093), as they stand in MMRY-AI/mmry src/Mnemo.Api/Services/EarlyRenewalService.cs
# on branch 32093/early-renewal-outcomes. The plugin prints whatever the server sends, so these
# cases guard the journey "Learn why MMRY stopped answering": each reason reaches the person
# whole, word for word, on Claude Code and on Codex.
#
# The wording is the API build's draft, pending cmo-mmry. When it changes, change it here too:
# these are copies, kept under the plugin's 300-character print limit by an API test
# (EarlyRenewalFailureMessageTests.Every_sentence_a_refused_request_can_carry_fits_the_300_characters_the_plugins_print).

RENEWAL_BANK_32093="Your credits are used up and the renewal payment needs a confirmation from your bank that cannot be given here. Nothing was charged. An account administrator can pay with a card that does not need confirmation at mmryai.com/account."
RENEWAL_BANK_KEPT_32093="Your credits are used up and the renewal payment is waiting for a confirmation from your bank. Nothing has been charged yet. An account administrator can confirm the payment on the open invoice in Manage Billing at mmryai.com/account."
RENEWAL_UNCONFIRMED_32093="Your credits are used up and the renewal could not be confirmed because the payment provider did not respond. If the payment was taken, your credits will be added within a few minutes. Please wait before trying again. If they are not added within 30 minutes, email info@mmryai.com."
RENEWAL_REFILL_PENDING_32093="Your renewal payment went through but your credits could not be added yet. They will be added within a few minutes. Please wait before trying again. If they are not added within 30 minutes, email info@mmryai.com."
RENEWAL_CARDLESS_TRIAL_32093="Your credits are used up and this free trial has no card on file, so it cannot start a paid plan by itself. To subscribe now, an account administrator can email info@mmryai.com; when the trial ends, they can subscribe at mmryai.com/account."

# What develop's API said for a bank confirmation before #32093, kept to show the cases red against it.
RENEWAL_OLD_WORDING_32093="Your credits are used up and the renewal payment did not go through. An account administrator can update the card at mmryai.com/account."

RENEWAL_REASONS_32093=(
    "$RENEWAL_BANK_32093"
    "$RENEWAL_BANK_KEPT_32093"
    "$RENEWAL_UNCONFIRMED_32093"
    "$RENEWAL_REFILL_PENDING_32093"
    "$RENEWAL_CARDLESS_TRIAL_32093"
)

# The body the API answers a refused request with. MMRY_32093_SERVER_SAYS, when set, stands in
# for the sentence the server sends while the case still expects the new one: that is how each
# case is seen red against the old wording (the plugin itself is unchanged by #32093).
renewal_402_body_32093() {
    local said="${MMRY_32093_SERVER_SAYS:-$1}"
    printf '{"error":"%s","code":"credits_exhausted"}' "$said"
}
