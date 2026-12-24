#pragma once

#include "relay_client.hpp"

#include <string>

namespace agent_pocket {

// Returns the canonical uppercase QR URI (e.g. "AGENTPOCKET://PAIR/WU2XSR4A-R4BG5N").
// Pure QR Alphanumeric charset so Version 2 (25x25) ECC-M can hold it compactly.
std::string BuildPairingQrUri(const PairingCode& pair);

// Renders a compact terminal UTF-8 QR code block for the given pairing code.
std::string RenderPairingQrTerminal(const PairingCode& pair,
                                    const std::string& indent = "    ");

// Renders a standalone SVG QR code for the given pairing code.
std::string RenderPairingQrSvg(const PairingCode& pair);

// Atomically writes ~/.agent-pocket/pairing.json and ~/.agent-pocket/pair-qr.html (0600).
void WritePairingQrFiles(const std::string& state_dir, const PairingCode& pair);

// Removes ~/.agent-pocket/pairing.json and ~/.agent-pocket/pair-qr.html once paired or revoked.
void RemovePairingQrFiles(const std::string& state_dir);

// Loads an active, non-expired PairingCode from ~/.agent-pocket/pairing.json if present.
bool TryLoadActivePairingCode(const std::string& state_dir, PairingCode* out_pair);

}  // namespace agent_pocket
