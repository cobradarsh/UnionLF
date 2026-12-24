// adapt_variadic <library>: does to EncoreGaps16.dylib what encore-patch does to apps (patcher/variadic.cpp), for types like Predicate.
#include "../patcher/rewrite.h"

#include <cstdio>
#include <fstream>
#include <iterator>

int main(int count, char **arguments) {
    if (count != 2) return 2;
    std::ifstream in(arguments[1], std::ios::binary);
    Bytes data((std::istreambuf_iterator<char>(in)), {});
    in.close();
    const int changed = encore_adapt_variadic(data);
    std::ofstream out(arguments[1], std::ios::binary | std::ios::trunc);
    out.write(reinterpret_cast<const char *>(data.data()), (std::streamsize)data.size());
    out.close();
    printf("%d variadic types and conformances made readable for iOS 16\n", changed);
    return out && changed ? 0 : 1;
}
