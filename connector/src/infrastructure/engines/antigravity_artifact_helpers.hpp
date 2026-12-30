#pragma once

#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <cctype>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

namespace agent_pocket::agy_artifacts {

struct ArtifactRef {
  std::string path;
  std::string file_name;
  std::string title;
  std::string summary;
  bool request_feedback = false;
};

inline std::string UnwrapJsonStringArg(const nlohmann::json& v) {
  if (!v.is_string()) return "";
  std::string raw = v.get<std::string>();
  if (raw.size() >= 2 && raw.front() == '"' && raw.back() == '"') {
    nlohmann::json parsed;
    if (ParseJsonText(raw, &parsed) && parsed.is_string()) {
      return parsed.get<std::string>();
    }
  }
  return raw;
}

inline bool ParseArtifactMetadataArg(const nlohmann::json& v, nlohmann::json* out) {
  if (!out) return false;
  if (v.is_object()) {
    *out = v;
    return true;
  }
  if (v.is_string()) {
    nlohmann::json parsed;
    if (ParseJsonText(v.get<std::string>(), &parsed) && parsed.is_object()) {
      *out = std::move(parsed);
      return true;
    }
  }
  return false;
}

inline std::string HumanizeFileName(const std::string& file_name) {
  std::filesystem::path p(file_name);
  std::string stem = p.stem().string();
  if (stem.empty()) stem = file_name;
  std::string out;
  bool cap_next = true;
  for (unsigned char ch : stem) {
    if (ch == '_' || ch == '-') {
      if (!out.empty() && out.back() != ' ') out.push_back(' ');
      cap_next = true;
    } else if (cap_next && ch < 128 && std::isalpha(ch)) {
      out.push_back(static_cast<char>(std::toupper(ch)));
      cap_next = false;
    } else {
      out.push_back(static_cast<char>(ch));
      cap_next = (ch == ' ');
    }
  }
  return Trim(out);
}

inline std::string DeriveArtifactTitle(const std::string& path, const std::string& file_name) {
  std::ifstream in(path);
  if (in.is_open()) {
    std::string line;
    bool in_frontmatter = false;
    for (int i = 0; i < 32 && std::getline(in, line); ++i) {
      std::string t = Trim(line);
      if (i == 0 && t == "---") {
        in_frontmatter = true;
        continue;
      }
      if (in_frontmatter) {
        if (t == "---") in_frontmatter = false;
        continue;
      }
      if (t.rfind("# ", 0) == 0 || t.rfind("## ", 0) == 0) {
        size_t start = t.find_first_not_of("# \t");
        if (start != std::string::npos) {
          std::string heading = Trim(t.substr(start));
          if (!heading.empty()) {
            return JsonlMirrorStore::TruncateUtf8Safe(heading, 96);
          }
        }
      }
    }
  }
  std::string pretty = HumanizeFileName(file_name);
  return pretty.empty() ? file_name : JsonlMirrorStore::TruncateUtf8Safe(pretty, 96);
}

inline std::string EncodeFileUrlPath(const std::string& path) {
  std::string out;
  out.reserve(path.size() + 16);
  for (unsigned char c : path) {
    if (c == ' ') {
      out += "%20";
    } else if (c == '#') {
      out += "%23";
    } else if (c == '(') {
      out += "%28";
    } else if (c == ')') {
      out += "%29";
    } else if (c == '?') {
      out += "%3F";
    } else {
      out.push_back(static_cast<char>(c));
    }
  }
  return out;
}

inline std::string EscapeParensForMarkdownRef(const std::string& json_str) {
  std::string out;
  out.reserve(json_str.size() + 8);
  for (char c : json_str) {
    if (c == '(') {
      out += "\\u0028";
    } else if (c == ')') {
      out += "\\u0029";
    } else if (c == '\r' || c == '\n') {
      out.push_back(' ');
    } else {
      out.push_back(c);
    }
  }
  return out;
}

inline std::string ArtifactPathMarker(const std::string& path) {
  nlohmann::json obj = {{"path", path}};
  return EscapeParensForMarkdownRef(obj.dump());
}

inline std::string FormatArtifactCardMarkdown(const ArtifactRef& art) {
  const std::string summary =
      JsonlMirrorStore::TruncateUtf8Safe(Trim(art.summary), 600);
  nlohmann::json meta = {
      {"v", 1},
      {"title", art.title},
      {"file", art.file_name},
      {"path", art.path},
      {"request_feedback", art.request_feedback},
  };
  if (!summary.empty()) meta["summary"] = summary;

  std::ostringstream oss;
  oss << "[//]: # (ap:artifact:" << EscapeParensForMarkdownRef(meta.dump()) << ")\n";
  oss << "📄 **" << art.title << "**";
  if (art.request_feedback) oss << " · 待确认";
  oss << "\n";
  if (!summary.empty()) {
    oss << "\n";
    std::istringstream ss(summary);
    std::string sline;
    while (std::getline(ss, sline)) {
      std::string trimmed = Trim(sline);
      if (trimmed.empty()) {
        oss << ">\n";
      } else {
        oss << "> " << trimmed << "\n";
      }
    }
  }
  oss << "\n[打开预览 · " << art.file_name << "](file://" << EncodeFileUrlPath(art.path) << ")";
  return oss.str();
}

inline bool IsArtifactWriteTool(const std::string& name) {
  return name == "write_file" || name == "edit_file" || name == "write_to_file" ||
         name == "replace_file_content" || name == "multi_replace_file_content";
}

inline std::vector<ArtifactRef> ExtractArtifactsFromPlannerLine(const std::string& line) {
  std::vector<ArtifactRef> out;
  if (line.find("ArtifactMetadata") == std::string::npos) return out;
  nlohmann::json d;
  if (!ParseJsonText(line, &d) || !d.is_object()) return out;
  if (JsonString(d, "type") != "PLANNER_RESPONSE") return out;
  if (!d.contains("tool_calls") || !d["tool_calls"].is_array()) return out;

  for (const auto& tc : d["tool_calls"]) {
    if (!tc.is_object() || !IsArtifactWriteTool(JsonString(tc, "name"))) continue;
    if (!tc.contains("args") || !tc["args"].is_object()) continue;
    const auto& args = tc["args"];
    if (!args.contains("ArtifactMetadata")) continue;

    nlohmann::json meta;
    if (!ParseArtifactMetadataArg(args["ArtifactMetadata"], &meta)) continue;
    if (!meta.value("UserFacing", false)) continue;

    std::string path;
    if (args.contains("Path")) {
      path = Trim(UnwrapJsonStringArg(args["Path"]));
    } else if (args.contains("TargetFile")) {
      path = Trim(UnwrapJsonStringArg(args["TargetFile"]));
    }
    if (path.empty()) continue;

    ArtifactRef ref;
    ref.path = path;
    ref.file_name = std::filesystem::path(path).filename().string();
    if (ref.file_name.empty()) ref.file_name = path;
    ref.title = DeriveArtifactTitle(ref.path, ref.file_name);
    ref.summary = Trim(JsonString(meta, "Summary"));
    ref.request_feedback = meta.value("RequestFeedback", false);
    out.push_back(std::move(ref));
  }
  return out;
}

inline void AppendArtifactsFromPlannerLine(const std::string& line,
                                           std::vector<SessionMessage>* msgs) {
  if (!msgs) return;
  auto artifacts = ExtractArtifactsFromPlannerLine(line);
  for (const auto& art : artifacts) {
    std::string formatted = FormatArtifactCardMarkdown(art);
    std::string path_needle = "\"path\":" + EscapeParensForMarkdownRef(nlohmann::json(art.path).dump());
    bool updated_existing = false;
    for (int i = static_cast<int>(msgs->size()) - 1; i >= 0; --i) {
      const auto& existing = (*msgs)[static_cast<size_t>(i)];
      if (existing.role == "user") break;
      if (existing.role == "assistant" &&
          existing.text.rfind("[//]: # (ap:artifact:", 0) == 0 &&
          existing.text.find(path_needle) != std::string::npos) {
        (*msgs)[static_cast<size_t>(i)].text = std::move(formatted);
        updated_existing = true;
        break;
      }
    }
    if (!updated_existing) {
      msgs->push_back({"assistant", std::move(formatted)});
    }
  }
}

}  // namespace agent_pocket::agy_artifacts
