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

// Atomically writes ~/.agent-pocket/pairing.json (0600) so `agent-pocket qr` can display it in shell.
void WritePairingQrFiles(const std::string& state_dir, const PairingCode& pair);

// Removes ~/.agent-pocket/pairing.json once paired or revoked.
void RemovePairingQrFiles(const std::string& state_dir);

// Loads an active, non-expired PairingCode from ~/.agent-pocket/pairing.json if present.
bool TryLoadActivePairingCode(const std::string& state_dir, PairingCode* out_pair);

}  // namespace agent_pocket
