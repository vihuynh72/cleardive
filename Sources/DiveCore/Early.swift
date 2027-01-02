/// Why a request is not met yet, although a model says that it is done. Models like to stop when something has only begun.
enum Early: String {
    case begun = "That has only begun. It had time to finish meanwhile: bring the result into view for the person, and say done when it is there."
    case handedBack = "The person wants all of it without having to say more. Go on by yourself until nothing of it is left."
    case left = "You say yourself that something is left. Do that now. What was sent, paid or ordered is never done again, and what only their hands can do is for hands. Say done when all of it is true, or with what cannot be done and why."

    /// `text` is what the model says at the end, and `request` what the person has said last.
    init?(_ text: String, for request: String) {
        // "Jazz is playing" and "The timer is running" are what somebody wanted. And a long answer tells about others, as in "The author
        // is answering questions".
        let work = #/(?i)\b(?:is|are|it's) (?:now |still |just )?(?:writing|loading|generating|thinking|preparing|uploading|sending|searching|processing|working|creating|building|answering|replying|responding|rendering|saving|translating)\b|^(?:asking|waiting|loading|generating|writing|sending|uploading|working|searching)\b/#
        if text.words < 13, text.contains(work) { self = .begun; return }
        // "Two days remaining" answers a question, and "nothing remains" is the end of it.
        let rest = #/(?i)\b(?:still (?:needs?|ha(?:s|ve) to|missing|to do)|not yet|un(?:tested|checked|verified|confirmed|finished)|not (?:been )?(?:tested|checked|verified|confirmed|finished)|except for|left to do|remain(?:s|ing))\b/#
        if text.replacing(#/(?i)\b(?:no|nothing|none|0)\b[\w ]*\bremain\w*/#, with: "").contains(rest), !CommandMatcher.isQuestion(request) { self = .left; return }
        // Whoever says only "next" wants one step.
        guard text.contains(#/(?i)\bsay ["“'‘]/#), CommandMatcher.request(in: request).words > 2 else { return nil }
        self = .handedBack
    }
}
