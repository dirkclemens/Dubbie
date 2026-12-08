#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/module-cache
xcrun swiftc -parse-as-library -module-cache-path .build/module-cache \
  Dubbie/Core/Models.swift Dubbie/Core/Scanner.swift \
  Dubbie/Core/ArchiveService.swift Tests/CoreChecks.swift -o .build/core-checks
.build/core-checks

xcrun swiftc -parse-as-library -module-cache-path .build/module-cache \
  Dubbie/Core/Models.swift Dubbie/Core/Scanner.swift \
  Dubbie/Core/ArchiveService.swift Dubbie/AppModel.swift \
  Tests/ReviewChecks.swift -o .build/review-checks
.build/review-checks
