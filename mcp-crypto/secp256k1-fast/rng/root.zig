const std = @import("std");

pub const chacha20 = @import("chacha20.zig");
pub const ChaCha20Rng = chacha20.ChaCha20Rng;

/// Motor de entropía / KDF endurecido (fuentes del SO + jitter + ASLR).
pub const entropy = @import("entropy.zig");
