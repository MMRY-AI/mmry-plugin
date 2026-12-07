# renewal-reasons-32093.bash: the sentences the API sends when an early renewal does not
# complete (#32093), as they stand in MMRY-AI/mmry src/Mnemo.Api/Services/EarlyRenewalService.cs
# on branch 32093/early-renewal-outcomes. The plugin prints whatever the server sends, so these
# cases guard the journey "Learn why MMRY stopped answering": each reason reaches the person
# whole, word for word, on Claude Code and on Codex.
#
# The wording was approved by cmo-mmry on 2026-12-03 (#32093). When it changes, change it here too:
# these are copies, kept under the plugin's 300-character print limit by an API test
# (EarlyRenewalFailureMessageTests.Every_sentence_a_refused_request_can_carry_fits_the_300_characters_the_plugins_print).

RENEWAL_BANK_32093="Your credits are used up, and your bank asked to confirm the renewal payment, which cannot be done here. Nothing was charged. An account administrator can pay with a card that does not need confirmation at mmryai.com/account."
RENEWAL_UNCONFIRMED_32093="Your credits are used up and the renewal could not be confirmed because the payment provider did not respond. If the payment was taken, your credits will be added within a few minutes. Please wait before trying again. If they are still missing after that, email info@mmryai.com."
RENEWAL_REFILL_PENDING_32093="Your renewal payment went through but your credits could not be added yet. They will be added within a few minutes. Please wait before trying again. If they are still missing after that, email info@mmryai.com."
RENEWAL_CARDLESS_TRIAL_32093="Your credits are used up, and this free trial has no card on file, so it cannot start a paid plan by itself. When the trial ends, an account administrator can subscribe at mmryai.com/account."
# Fix round 3 (cmo-mmry 446, 2026-12-03): a renewal payment still processing at the bank, and the
# renewal retry sentence for a renewal stopped before any payment was asked for.
RENEWAL_PROCESSING_32093="Your credits are used up, and your renewal payment is still being processed. Your credits will be added once it goes through, so please try again later. If they are still missing after that, email info@mmryai.com."
RENEWAL_RETRY_32093="Your credits are used up, and your plan could not be renewed just now. Nothing was charged. Please try again in a few minutes."
# Fix round 3d (cmo-mmry 446, 2026-12-03): an earlier renewal payment was declined and its
# invoice is still open, so no new renewal starts beside it (OpenRenewalDeclinedMessage).
RENEWAL_OPEN_DECLINED_32093="Your credits are used up, and your last renewal payment did not go through, so nothing was charged. An account administrator can update the card at mmryai.com/account, and you can try again in about a day."
# Fix round 8b (cmo-mmry, 2026-12-06): a payment for an earlier renewal went through on a bill that
# nothing refills, so no new renewal is charged and support adds the credits (EarlierPaymentTakenMessage,
# built from SupportContact). Added to the matrix in fix round 10 (Codex round 10, non-blocking P).
RENEWAL_EARLIER_PAYMENT_TAKEN_32093="Your credits are used up, and a payment for an earlier renewal went through, so we have not charged you again. Please email info@mmryai.com and support will add the credits you paid for to your team's credit pool."

# What develop's API said for a bank confirmation before #32093, kept to show the cases red against it.
RENEWAL_OLD_WORDING_32093="Your credits are used up and the renewal payment did not go through. An account administrator can update the card at mmryai.com/account."

RENEWAL_REASONS_32093=(
    "$RENEWAL_BANK_32093"
    "$RENEWAL_UNCONFIRMED_32093"
    "$RENEWAL_REFILL_PENDING_32093"
    "$RENEWAL_CARDLESS_TRIAL_32093"
    "$RENEWAL_PROCESSING_32093"
    "$RENEWAL_RETRY_32093"
    "$RENEWAL_OPEN_DECLINED_32093"
    "$RENEWAL_EARLIER_PAYMENT_TAKEN_32093"
)

# The body the API answers a refused request with. MMRY_32093_SERVER_SAYS, when set, stands in
# for the sentence the server sends while the case still expects the new one: that is how each
# case is seen red against the old wording (the plugin itself is unchanged by #32093).
renewal_402_body_32093() {
    local said="${MMRY_32093_SERVER_SAYS:-$1}"
    printf '{"error":"%s","code":"credits_exhausted"}' "$said"
}
