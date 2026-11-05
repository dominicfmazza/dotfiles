// A shpool reattach resizes the pty but does not replay the kitty keyboard
// flags, so the new kitty window starts with flags 0. On each resize in a
// shpool session, set flags 7 in place. CSI = 7 ; 1 u sets the current
// flags with no push, so the pop at exit stays balanced.

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { isKittyProtocolActive } from "@earendil-works/pi-tui";

const SET_KITTY_FLAGS = "\x1b[=7;1u";

export default function (pi: ExtensionAPI) {
	const onResize = () => {
		if (isKittyProtocolActive()) process.stdout.write(SET_KITTY_FLAGS);
	};

	pi.on("session_start", async () => {
		if (!process.env.SHPOOL_SESSION_NAME || !process.stdout.isTTY) return;
		process.stdout.off("resize", onResize);
		process.stdout.on("resize", onResize);
	});

	pi.on("session_shutdown", async () => {
		process.stdout.off("resize", onResize);
	});
}
