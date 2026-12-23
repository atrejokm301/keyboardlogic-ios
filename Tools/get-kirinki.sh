#!/bin/zsh
# Kirinki-110M's iPhone files for the keyboard (beta 31): fetched from its makers' page at one fixed commit, each checked
# against its SHA-256 before it's kept. They go to Kirinki/, which git ignores (78 MB), and ship inside the keyboard.
# Not fetched: its clean-up model (KirinkiEdit), which the keyboard doesn't use (GentleCleanup says why).
# Kirinki-110M by Feanor Labs / Auri, built on NVIDIA Parakeet-TDT-CTC-110M, CC BY 4.0: the credit stays visible in the app.
# Its last layer (kirinki-joint.bin, 5.6 MB) is made by Tools/kirinki-joint.py from the trainable version (459 MB).
# Usage: Tools/get-kirinki.sh            fetches what's missing or wrong
#        Tools/get-kirinki.sh --check    only checks (build-release.sh does this)
set -eu
COMMIT=88389c943868e346a8588d456ee0163779a4be43
FROM="https://huggingface.co/FeanorLabs/Kirinki-110M/resolve/$COMMIT/coreml"
TO="${0:A:h:h}/Kirinki"
mkdir -p "$TO"
wrong=0
while read -r sum file; do
  [[ -n "$sum" ]] || continue
  if [[ -f "$TO/$file" && "$(shasum -a 256 "$TO/$file" | cut -d' ' -f1)" == "$sum" ]]; then continue; fi
  if [[ "${1:-}" == "--check" || "$file" == kirinki-joint.bin ]]; then print "missing or wrong: $file"; wrong=1; continue; fi
  mkdir -p "$TO/${file:h}"
  curl -sS -L --fail -o "$TO/$file.part" "$FROM/$file"
  got="$(shasum -a 256 "$TO/$file.part" | cut -d' ' -f1)"
  if [[ "$got" != "$sum" ]]; then rm -f "$TO/$file.part"; print "NOT KEPT, its fingerprint is wrong: $file"; wrong=1; continue; fi
  mv "$TO/$file.part" "$TO/$file"
  print "fetched $file"
done <<'SUMS'
9d9164f2854a461c5eec3782e9dcbc9fa6267a6d78291f320f271780f5a23e0a Decoder.mlmodelc/analytics/coremldata.bin
598e12377367393e8541761d9b72371a4b5c1d13c5a5731b6cbcdbe90082b2e9 Decoder.mlmodelc/coremldata.bin
ee7c7a8efe54c931dacab854ffa3940a10f89f6b63a26d903ef251463e6f827e Decoder.mlmodelc/metadata.json
fae959dfe7fc911183b019d4eada593ba29ccec198eb02b65a736a35036dfa98 Decoder.mlmodelc/model.mil
aad9e4ebc975318b1fe0935a822f6f6a7fac700b8822ab76fac3e7e28424bb12 Decoder.mlmodelc/weights/weight.bin
9281f70a91fd2e3a64a1c1ca5c8df9e2059373afb4c62be2381a68360d22b187 JointDecision.mlmodelc/analytics/coremldata.bin
b5c3c30ed1889fee6bbda131811afdbc14efda0ab5070b62c236195d53bb9058 JointDecision.mlmodelc/coremldata.bin
88af27af4d3d1d35ddb74194481bf1965d9d6306c817af7cb4bd13ada898eb6f JointDecision.mlmodelc/metadata.json
3322d72585b97797dc5f6d2094a293e4c70e5e20169edbe81b6e6ad6b69a4d2f JointDecision.mlmodelc/model.mil
a5d7fa86a62d17351e5d2198f67cf5078029d3a8f56793e0f9befe24e7cace6e JointDecision.mlmodelc/weights/weight.bin
e98fcf64e05e1e2d67941a35e8034034b672773f33a28e6d1414a304ced5ecad parakeet_vocab.json
0dc5726fa60ac6df615b60bacb409db4363109dcf366819179f55876ae270f14 Preprocessor.mlmodelc/analytics/coremldata.bin
40ab964984a8066cff14188533630c819515b442179205e67ba3ac00daf34fe9 Preprocessor.mlmodelc/coremldata.bin
ed604d9c721423cc962d815fff6e2d434393cefbd8f53399ffc09a41b8909fde Preprocessor.mlmodelc/metadata.json
e89a7858d3b03ed673091d2d2154d6a097dfd0fb48906971ac9815a19666d316 Preprocessor.mlmodelc/model.mil
410f23c74b7e8cf5499ff0c21f991326c54a49bdf8b4dd850ad1a2efe14458e8 Preprocessor.mlmodelc/weights/weight.bin
f11b24ad1e38be3b90ee2a16b605d15f5e59c16fa79905e732e8105be1102305 kirinki-joint.bin
SUMS
(( wrong == 0 )) || { print "Kirinki's files aren't complete (kirinki-joint.bin is made by Tools/kirinki-joint.py)"; exit 1; }
print "Kirinki's files: complete, every fingerprint right"
