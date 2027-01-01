# canceled-trial-36577.bash: the two sentences the API sends when a canceled free trial is out of
# credits (#36577), as they stand in MMRY-AI/mmry on branch 36577/page:
#   CT1, an administrator: EarlyRenewalService.CanceledTrialMessage (src/Mnemo.Api/Services/EarlyRenewalService.cs)
#   CT2, a member: CreditMiddleware.CanceledTrialMemberMessage (src/Mnemo.Api/Middleware/CreditMiddleware.cs)
# The server picks the sentence by the reader's role; the plugin is not told the role and prints what
# it was sent. So "an administrator" and "a member" below are which of the two the stand-in sends.
# These are copies of approved wording: when it changes there, change it here too.

CT1_36577="Your credits are used up. This free trial has been canceled, so it does not start a paid plan early and nothing was charged. Requests stop until the trial ends on the date shown at mmryai.com/account."
CT2_36577="Your team's credits are used up, and this free trial has been canceled, so nothing was charged. Ask your account administrator if you need it to keep working."

# The 402 body (CreditErrorResponse). MMRY_36577_SERVER_SAYS, when set, is the sentence the stand-in
# sends while the case still expects CT1 or CT2: that is how each case is seen red.
canceled_trial_402_body_36577() {
    printf '{"error":"%s","code":"credits_exhausted"}' "${MMRY_36577_SERVER_SAYS:-$1}"
}
