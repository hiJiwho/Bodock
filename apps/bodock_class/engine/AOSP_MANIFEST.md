# Verbatim AOSP Launcher3 Engine Manifest

- **Upstream Repository**: `https://android.googlesource.com/platform/packages/apps/Launcher3`
- **Upstream Commit**: `2663cf0` (`Merge "Merge 25Q1 (ab/BP1A.250305.020) to AOSP main" into main`)
- **Policy**: Every file under `engine/aosp-src/` is copied **byte-for-byte verbatim** from AOSP `Launcher3/src/`. Zero modifications are permitted.

## Copied Files & SHA-256 Checksums

| File | SHA-256 | Role |
|---|---|---|
| `com/android/launcher3/util/CellAndSpan.java` | `130d0ee81764b61917b8506b7cd402b9c921994eeb09954893b723eb91fe1dd2` | Grid cell coordinate & span base class |
| `com/android/launcher3/util/GridOccupancy.java` | `c09fa98c1fd070440ec7051c1c3f1a2f8aa0977e5f3e4c54f18ad05fb5cde9c1` | 2D cell occupancy tracker & vacant cell finder |
| `com/android/launcher3/util/IntArray.java` | `fcd37c35e82a4f771ae9dfa0f9eb13a030116ab588e631435ef6db0544c83b6d` | Primitive int growing array (screen ordering) |
| `com/android/launcher3/util/IntSet.java` | `c67e68b451bf520b3a0c01e9eec8da722dfc4ca6fa1564867182bcf89244ac77` | Sorted primitive int set |
| `com/android/launcher3/util/LabelComparator.java` | `4e6cd4dfd1e1e07c003aac12f1b7e44b4708104aa7aeba52fbb11ef8ec582e80` | Locale-aware All Apps label comparator |
| `com/android/launcher3/util/Thunk.java` | `f94a3f3058431075b0170462cd0e6d981a04f5a43dc70398f3a5153ea8701b18` | Synthetic-method avoidance annotation |
| `com/android/launcher3/celllayout/CellPosMapper.java` | `7c7f99d6d3f044150a50fe82980852982c6385000c7865acfebe77fae7451723` | Model ↔ Presenter grid & hotseat mapper |
| `com/android/launcher3/celllayout/CellLayoutLayoutParams.java` | `a6fbe4a5f5f0036dcbd07472a085be6b1240d31f69ce42fc80f138e27c9922c4` | Cell layout params & temp reorder coordinates |
| `com/android/launcher3/celllayout/ReorderAlgorithm.java` | `9dafe0de6b4c20b1c8c565914480a57be883da2d3c4bb34a72674022e6b68636` | AOSP push/swap/closest-space drag reorder engine |
| `com/android/launcher3/celllayout/ItemConfiguration.kt` | `3e72b3082e8828f9b1351c3c699213baa6ae06d8075a7de26fe032f2c43619a1` | Reorder solution state & save/restore snapshot |
| `com/android/launcher3/celllayout/ReorderParameters.kt` | `71cb10aa5a610f7c792865dc95a7d3e5dc53cfc1d7a5fc14a0a809575ee7c85f` | Reorder calculation parameters |
| `com/android/launcher3/celllayout/ViewCluster.kt` | `3753c979e0ee2995d46010eee5049817e75a20f3311ee6863eb5c34fd279cd4c` | Cluster edge detection & push shifting |
| `com/android/launcher3/folder/FolderGridOrganizer.java` | `dd66d52d2f4e865411f38b70d77730f40ad93f9dfeb15098ab96a57c27674385` | Dynamic folder grid sizing & 2x2 preview layout |

## Verify Locally / CI
```bash
cd engine/aosp-src && shasum -a 256 -c ../aosp-checksums.sha256
# or on Linux:
cd engine/aosp-src && sha256sum -c ../aosp-checksums.sha256
```
