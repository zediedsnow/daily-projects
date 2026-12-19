#!/usr/bin/env bash
# Download the real-world Bison grammars used in results/real_grammars.txt (not vendored here).
set -euo pipefail
D=${1:-real}
mkdir -p "$D"
get() { curl -sSfL -o "$D/$2" "https://raw.githubusercontent.com/$1"; echo "$D/$2: $(wc -l < "$D/$2") lines"; }
get postgres/postgres/master/src/backend/parser/gram.y          pg_gram.y
get postgres/postgres/master/src/pl/plpgsql/src/pl_gram.y        plpgsql.y
get postgres/postgres/master/src/backend/utils/adt/jsonpath_gram.y jsonpath.y
get php/php-src/master/Zend/zend_language_parser.y               php.y
get mysql/mysql-server/trunk/sql/sql_yacc.yy                     mysql.y
