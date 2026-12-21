# Camera compatibility

Processor catalogue reviewed 1 December 2026; validation status reconciled against the later records in CAMERA_UPLOAD.md. X-Processor 5 is a product-family criterion, not proof of equal USB commands, slot layouts or recipe fields. The app enables transfers only through an explicit model/firmware profile. CameraBankReader checks it before reading or changing a selector.

## Enabled transfer profile

**X-M5 firmware 1.30, C1–C4.** Download was hardware-tested. Bounded sandboxed GUI name-only upload/restoration, restored-name power-cycle persistence, and a Clarity upload/restoration passed on 6 December. These results do not validate every setting, failure path or full-camera backup restore; native disconnect/error tests remain pending. Existing CAMERA_IMPORT_VALIDATION.md and CAMERA_UPLOAD.md retain the actual validation record. No broader firmware range is inferred.

## Processor-family targets

The following manufacturer pages identify X-Processor 5. They establish the processor only. None of the additional models is enabled for USB recipe transfer or given an assumed copy of the X-M5 settings profile.

| Model | Manufacturer reference | Transfer status |
| --- | --- | --- |
| X-M5 | [Specifications](https://www.fujifilm-x.com/global/products/cameras/x-m5/specifications/) | Experimental profile: 1.30 |
| X-H2S | [Product](https://www.fujifilm-x.com/global/products/cameras/x-h2s/) | Not enabled |
| X-H2 | [Specifications](https://www.fujifilm-x.com/en-gb/products/cameras/x-h2/specifications/) | Not enabled |
| X-T5 | [Specifications](https://www.fujifilm-x.com/en-us/products/cameras/x-t5/specifications/) | Not enabled |
| X-S20 | [Specifications](https://www.fujifilm-x.com/global/products/cameras/x-s20/specifications/) | Not enabled |
| X-T50 | [Product](https://www.fujifilm-x.com/global/products/cameras/x-t50/) | Not enabled |
| X100VI | [Product](https://www.fujifilm-x.com/global/products/cameras/x100vi/) | Not enabled |
| X-E5 | [Specifications](https://www.fujifilm-x.com/global/products/cameras/x-e5/specifications/) | Not enabled |
| X-T30 III | [Product](https://www.fujifilm-x.com/global/products/cameras/x-t30-iii/) | Not enabled |
| GFX100 II | [Specifications](https://www.fujifilm-x.com/global/products/cameras/gfx100-ii/specifications/) | Not enabled |
| GFX100S II | [Specifications](https://www.fujifilm-x.com/global/products/cameras/gfx100s-ii/specifications/) | Not enabled |
| GFX100RF | [Specifications](https://www.fujifilm-x.com/global/products/cameras/gfx100rf/specifications/) | Not enabled |
| GFX ETERNA 55 | [Specifications](https://www.fujifilm-x.com/global/products/cameras/gfx-eterna-55/specifications/) | Not enabled; recipe/slot applicability also needs investigation |

This is a dated, researched catalogue, not a promise that future models or every processor-family product are compatible. The source links are also available from Library → Camera compatibility. The offline editor currently uses X-M5 settings only.

## Evidence needed to enable another model

1. Establish exact model, firmware, still-photo recipe applicability, custom slot count and still/movie assignment behavior from owning documentation and bounded inspection.
2. Define that model's settings/enum/range/dependency and USB property/selector profile. Do not expand the X-M5 selector command's C1–C4 range speculatively.
3. Use synthetic fixtures for unknown/missing properties, mismatch refusal, encodings and limits before hardware work.
4. When the owner resumes camera testing, validate download/restoration first with an untouched official backup and agreed recovery route. Obtain the destination-specific approval needed for any physical overwrite test, with a verified local snapshot and readback.
5. Record supported firmware and actual test evidence. Full GUI upload support requires the GUI path to pass, not just a shared utility.

Additional-model hardware validation and native disconnect/error testing remain pending. Future camera actions require their own agreed scope and backup readiness. No profile is enabled merely because a camera appears in the catalogue.
