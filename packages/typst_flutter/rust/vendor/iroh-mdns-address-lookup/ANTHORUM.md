# iroh-mdns-address-lookup 0.6.1, one change

From crates.io, unchanged apart from this (licences beside it, from
`n0-computer/iroh-address-lookups`):

- `src/lib.rs`, where the endpoint's addresses change (`interfaces`): every
  IPv4 address of this device is also given to the discoverer as a network to
  speak and listen on, and taken away when the device loses it.
- Its example and dev-dependencies are left out.

Why: the published crate announces and listens only on the network that leads
to the internet. A phone that shares its connection (a hotspot) has the phones
that joined it on another network, so paired devices did not find each other
there once both apps had been restarted
(`../../src/p2p_node/tests.rs`, `paired_devices_meet_off_the_main_network`).
With a newer version, copy it here and make the same change, or drop this copy
once the crate does it itself.
