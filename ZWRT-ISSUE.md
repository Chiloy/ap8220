# zmeshd deauthenticates a station still associated when reflected IGMP moves its bridge FDB entry

## Describe the bug

On a downstream AP8220 build using the upstream ZWRT ZMesh packages, a reflected IGMP report causes the bridge to learn an active station on the wired uplink. The local zmeshd daemon reacts to the FDB move as if the station roamed away and deauthenticates it. This is a report about the shared ZMesh code. The hardware reproduction was on a downstream image.

## ZWRT version

Observed ZMesh source: 8c7d5d7d8e35ba95b1d488324064ae93f624ff80.

Upstream master source inspection: 9233f0dc42ac6e17e0de81ff5e6af757b7cb2ac6.

## ZWRT release

Downstream Chiloy/ap8220 Linux 7.3.11, build revision r40074+5276513691401-48cfcff14d4e.

## ZWRT target/subtarget

qualcommax/ipq807x

## Device

Aliyun AP8220 as a ZMesh Agent, connected through a Sirivision 5×2.5G + 1×10G SFP switch running V2.0.1. AP on Port 1, controller router on Port 5. Client is a Philips TV. The TV MAC is redacted as 64:E0:03:xx:xx:xx.

## Image kind

Self-built image.

## Steps to reproduce

1. Keep IGMP Snooping enabled on the switch and connect the TV to an AP8220 2.4 GHz WLAN.
2. Observe the WPA handshake and the TV's IGMP report. On this switch the original IPv4 and IGMP bytes also arrive back at the AP's wired port, with only Ethernet padding added.
3. Compare bridge FDB notifications, zmeshd reactive migration counters, and over-the-air management frames for the station.

## Actual behaviour

- In the test topology, IGMP reports entered switch Port 1 and were mirrored leaving the same port. No matching reports were seen on Port 4 or Port 5 in the synchronous captures. Twenty TV reports were matched to twenty returns at the AP. A typical return took about 120 ms.
- The station FDB entry alternated between the local AP interface and the wired uplink. Reactive migration counters rose and the station was the last reported MAC. Over-the-air captures showed AP-originated deauthentication frames with reason 3 shortly after successful handshakes.
- With only the AP's zmeshd paused, the TV remained associated during the test window. Pausing only zmesh-agent did not stop the loop. Disabling switch IGMP Snooping stopped the reflection and the disconnects, and restoring Snooping restored the symptom. Setting switch Port 5 as a static multicast router port did not resolve it.

## Expected behaviour

A new wired FDB entry alone should not deauthenticate a station still associated and authorized on its original local AP interface. A confirmed roam should still trigger normal cleanup.

## zwrt-ppu-selftest output

Not applicable on the affected AP8220. This device is Qualcomm IPQ807x with NSS rather than a ZTE NNP target. No NNP self-test result is claimed for this reproduction.

## Additional info

The shared path is zmeshd_datapath_handle_fdb_learn → dp_on_port_roam → zmeshd_local_hapd_del_client → hostapd DEAUTHENTICATE reason=3.

The downstream patch checks the live hostapd station flags for the original AP before treating a move to a non-local-BSS port as a reason to deauthenticate. This patch does not fix the switch reflection or run before the datapath's FDB flush. Hardware regression testing of the patch, including real inter-AP roaming with Snooping and NSS enabled, is pending.

## Diffconfig

The exact downstream build profile is in Chiloy/ap8220 at revision 48cfcff14d4e, path .github/configs/aliyun-ap8220-7.3.config. This profile is the build input, and the generated diffconfig from that historical build is unavailable.
