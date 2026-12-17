#!/usr/bin/env bash
# Build argand.jar (needs kotlinc 2.x on PATH or KOTLINC set) and a small launcher.
set -euo pipefail
cd "$(dirname "$0")"
KOTLINC="${KOTLINC:-kotlinc}"
"$KOTLINC" src/*.kt -include-runtime -d argand.jar 2>&1 | grep -v '^warning' || true
test -f argand.jar
printf '#!/usr/bin/env bash\nexec java -Xss64m -jar "$(dirname "$0")/argand.jar" "$@"\n' > argand
chmod +x argand
echo "built argand.jar"
