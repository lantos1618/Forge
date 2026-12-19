#pragma once
#include <cstdint>
#include <string_view>
namespace cad {
using TagId = std::uint64_t;
struct FeatureRef {
    TagId tag{};
    constexpr bool operator==(const FeatureRef&) const = default;
};
inline constexpr TagId fnvOffset = 14695981039346656037ULL;
inline constexpr TagId fnvPrime = 1099511628211ULL;
constexpr TagId tagId(std::string_view key) {
    TagId id = fnvOffset;
    for (unsigned char c : key) id = (id ^ c) * fnvPrime;
    return id;
}
constexpr TagId childTag(TagId parent, std::uint64_t key) {
    // Fixed byte order keeps paths stable across machines.
    for (std::size_t i = 0; i < sizeof(key); ++i) {
        parent = (parent ^ (key & 0xff)) * fnvPrime;
        key >>= 8;
    }
    return parent;
}
}
