// Type lookup by mangled name for what the iOS 16 runtime cannot decode: parameter packs (`QP`, `Qp`), integer
// generic arguments (`$`), typed throws, @isolated(any), `sending` and nonisolated(nonsending) function types, and
// names resolved against a pack-generic context (iOS 16 ignores the pack shape words and reads the wrong slot).
//
// This is Encore's scripts/modern/swiftrt/proto/lookup.cpp (commit d8a366a, GPL-3.0; ports of parts of the Swift 6.4.2
// runtime, Apache 2.0 with Runtime Library Exception). Encore's desktop edition has it, Encore Lite does not: there the
// types stay unresolved, and an app that has one in its first screen crashes when it opens. What is different here:
//  * EncoreApps16 hooks libswiftCore's swift_getTypeByMangledName and offers every name to its own small
//    encore_resolve_type_name, which knows one type of AppIntents. install() puts the one below in its place, and
//    appIntentsSpecification() keeps that type (the original also misses an argument and would write to address 0).
//  * install() also starts EncoreApps16's own support for instantiating such types (Encore's packs.cpp), see there.
//  * getOpaqueTypeMetadata() finds the types behind `some P` in a variadic context.
//  * swift_getWitnessTable copies packs of witness tables that a caller has on its stack.
//  * swift_initClassMetadata2 finds the methods of a variadic class.
//  * swift_allocateGenericClassMetadata and swift_allocateGenericValueMetadata copy only as many arguments as there are.
//  * nameForObjectiveC() names classes that iOS 16 has no name for.
//  * ElleKit is the copy next to this library.
//
// EncoreApps16 offers a name first, and again (systemFailed) after the system runtime failed on it: iOS 16 rejects a
// generic type with a Swift 6 requirement such as ~Copyable, so it finds no `Mutex<State>` although the type exists.
//
// Decoding uses the Swift 6.4.2 demangler and TypeDecoder.h (tools/build_gaps.sh gets them); the builder and the
// substitution and requirement code are ports of swift-6.4.2 stdlib/public/runtime/MetadataLookup.cpp and
// ProtocolConformance.cpp that construct metadata through public runtime entry points (EncoreApps16 makes
// swift_getGenericMetadata pack-aware).
#include "Private.h"   // MetadataPackOrValue, TypeReferenceOwnership
#include "swift/ABI/Metadata.h"
#include "swift/Demangling/Demangler.h"
#include "swift/Demangling/TypeDecoder.h"
#include "swift/Runtime/Casting.h"
#include "swift/Runtime/Metadata.h"
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <functional>
#include <inttypes.h>
#include <mach-o/dyld.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <objc/runtime.h>
#include <os/log.h>
#include <pthread.h>
#include <string>
#include <vector>

using namespace swift;
using namespace swift::Demangle;

extern "C" SWIFT_CC(swift) const Metadata *swift_getTypeByMangledNameInContext(const char *, size_t, const void *,
                                                                               const void *const *);
extern "C" SWIFT_CC(swift) MetadataResponse swift_getOpaqueTypeMetadata(MetadataRequest, const void *const *,
                                                                        const void *, unsigned);
// EncoreApps16's stand-in for an AppIntents type, see appIntentsSpecification().
extern "C" const char specificationDescriptor __asm__("_$s10AppIntents28ResolverSpecificationBuilderO0D0VMn");
extern "C" SWIFT_CC(swift) MetadataResponse specificationMetadata(MetadataRequest)
    __asm__("_$s10AppIntents28ResolverSpecificationBuilderO0D0VMa");

// Internal to libswiftCore, referenced by the ABI headers and the demangler.
void swift::fatalError(uint32_t, const char *format, ...) {
  char message[512];
  va_list args;
  va_start(args, format);
  vsnprintf(message, sizeof message, format, args);
  va_end(args);
  os_log_fault(OS_LOG_DEFAULT, "encore: %{public}s", message);
  abort();
}

// These two are used by Metadata.h and internal to libswiftCore too. The first is as in Encore's shims/missing/runtime/VariadicGenerics.cpp.
int32_t swift::getResilientImmediateMembersOffset(const ClassDescriptor *description) {
  auto &storedBounds = *description->ResilientMetadataBounds.get();
  ptrdiff_t result;
  if (storedBounds.tryGetImmediateMembersOffset(result)) return result / sizeof(void *);
  // Not computed yet: the class's metadata accessor fills the bounds.
  if (!description->isGeneric()) (void)description->getAccessFunction()(MetadataState::Abstract);
  if (storedBounds.tryGetImmediateMembersOffset(result)) return result / sizeof(void *);
  __builtin_trap();
}

ClassMetadataBounds swift::getResilientMetadataBounds(const ClassDescriptor *description) {
  auto &storedBounds = *description->ResilientMetadataBounds.get();
  ClassMetadataBounds bounds;
  if (!storedBounds.tryGet(bounds) && !description->isGeneric()) (void)description->getAccessFunction()(MetadataState::Abstract);
  if (storedBounds.tryGet(bounds)) return bounds;
  __builtin_trap();
}

const GenericParamDescriptor swift::ImplicitGenericParamDescriptors[MaxNumImplicitGenericParamDescriptors] = {
#define D GenericParamDescriptor::implicit()
#define D8 D, D, D, D, D, D, D, D
  D8, D8, D8, D8, D8, D8, D8, D8
#undef D8
#undef D
};

namespace {

// ------------------------------------------------------------------------------------------- substitutions

struct Substitution {
  virtual MetadataPackOrValue get(unsigned depth, unsigned index) const = 0;
};

// The caller's (iOS 16 runtime) substitution callback. Correct for contexts without packs.
struct CallerSubstitution : Substitution {
  const std::function<const Metadata *(unsigned, unsigned)> *callback;
  MetadataPackOrValue get(unsigned depth, unsigned index) const override {
    if (!callback || !*callback) return MetadataPackOrValue();
    return MetadataPackOrValue((*callback)(depth, index));
  }
};

// SubstGenericParametersFromMetadata for a pack-generic context: [shape counts][key arguments][witness tables].
struct PackContextSubstitution : Substitution {
  struct Level {
    llvm::ArrayRef<GenericParamDescriptor> params;
    unsigned keyBefore;
  };
  std::vector<Level> levels;
  decltype(static_cast<const ContextDescriptor *>(nullptr)->getGenericContext()) generics = nullptr;
  const void *const *args = nullptr;
  unsigned numShapeClasses = 0;

  unsigned build(const ContextDescriptor *context) {
    if (!context) return 0;
    const ContextDescriptor *parent = context->Parent.get();
    unsigned keyBefore = build(parent);
    if (!context->isGeneric()) return keyBefore;
    unsigned parentCount = parent ? parent->getNumGenericParams() : 0;
    unsigned count = context->getNumGenericParams();
    if (count <= parentCount) return keyBefore;
    auto params = context->getGenericContext()->getGenericParams().slice(parentCount, count - parentCount);
    unsigned here = 0;
    for (const auto &p : params) here += p.hasKeyArgument();
    levels.push_back({params, keyBefore});
    return keyBefore + here;
  }

  void setup(const ContextDescriptor *context, const void *const *arguments) {
    args = arguments;
    generics = context->getGenericContext();
    numShapeClasses = generics->getGenericPackShapeHeader().NumShapeClasses;
    build(context);
  }

  MetadataPackOrValue get(unsigned depth, unsigned index) const override {
    if (depth >= levels.size()) return MetadataPackOrValue();
    const Level &level = levels[depth];
    if (index >= level.params.size() || !level.params[index].hasKeyArgument()) return MetadataPackOrValue();
    unsigned flat = numShapeClasses + level.keyBefore;
    for (unsigned i = 0; i < index; i++) flat += level.params[i].hasKeyArgument();
    const void *value = args[flat];
    if (level.params[index].getKind() == GenericParamKind::TypePack) {
      for (const auto &pack : generics->getGenericPackShapeDescriptors()) {
        if (pack.Index != flat || pack.Kind != GenericPackKind::Metadata) continue;
        size_t count = reinterpret_cast<size_t>(args[pack.ShapeClass]);
        if (!((uintptr_t)value & 1))   // a caller's on-stack pack (opaque type arguments)
          value = (const void *)((uintptr_t)swift_allocateMetadataPack((const Metadata *const *)value, count));
        break;
      }
    }
    return MetadataPackOrValue(value);
  }
};

// Generic arguments "as written", used while checking a type's requirements.
struct WrittenSubstitution : Substitution {
  const std::vector<MetadataPackOrValue> *args;
  const std::vector<unsigned> *counts;
  MetadataPackOrValue get(unsigned depth, unsigned index) const override {
    if (depth >= counts->size()) return MetadataPackOrValue();
    unsigned flat = index + (depth ? (*counts)[depth - 1] : 0);
    if (flat >= (*counts)[depth] || flat >= args->size()) return MetadataPackOrValue();
    return (*args)[flat];
  }
};

// ------------------------------------------------------------------------------------------------ demangling

NodePointer demangleRef(Demangler &dem, StringRef name) {
  return dem.demangleType(name, [&dem](SymbolicReferenceKind kind, Directness direct, int32_t offset,
                                       const void *base) -> NodePointer {
    uintptr_t ptr = (uintptr_t)base + offset;
    if (direct == Directness::Indirect) ptr = *(const uintptr_t *)ptr;
    if (!ptr) return nullptr;
    Node::Kind nodeKind;
    switch (kind) {
    case SymbolicReferenceKind::Context: {
      auto descriptor = (const ContextDescriptor *)ptr;
      if (descriptor->getKind() == ContextDescriptorKind::Protocol)
        nodeKind = Node::Kind::ProtocolSymbolicReference;
      else if (descriptor->getKind() == ContextDescriptorKind::OpaqueType)
        nodeKind = Node::Kind::OpaqueTypeDescriptorSymbolicReference;
      else if (isa<TypeContextDescriptor>(descriptor)) {
        auto type = dem.createNode(Node::Kind::Type);
        type->addChild(dem.createNode(Node::Kind::TypeSymbolicReference, ptr), dem);
        return type;
      } else
        return nullptr;
      break;
    }
    case SymbolicReferenceKind::UniqueExtendedExistentialTypeShape:
      nodeKind = Node::Kind::UniqueExtendedExistentialTypeShapeSymbolicReference;
      break;
    case SymbolicReferenceKind::NonUniqueExtendedExistentialTypeShape:
      nodeKind = Node::Kind::NonUniqueExtendedExistentialTypeShapeSymbolicReference;
      break;
    case SymbolicReferenceKind::ObjectiveCProtocol:
      nodeKind = Node::Kind::ObjectiveCProtocolSymbolicReference;
      break;
    default:
      return nullptr;   // accessor functions are whole names and never need this resolver
    }
    return dem.createNode(nodeKind, ptr);
  });
}

enum : unsigned { NeedsResolver = 1, HasGenericParam = 2 };

unsigned features(NodePointer node, unsigned depth = 0) {
  if (!node || depth > 512) return 0;
  unsigned found = 0;
  switch (node->getKind()) {
  case Node::Kind::Pack:
  case Node::Kind::PackExpansion:
  case Node::Kind::Integer:
  case Node::Kind::NegativeInteger:
  case Node::Kind::TypedThrowsAnnotation:
  case Node::Kind::IsolatedAnyFunctionType:
  case Node::Kind::SendingResultFunctionType:
  case Node::Kind::Sending:
  case Node::Kind::NonIsolatedCallerFunctionType:
    found = NeedsResolver;
    break;
  case Node::Kind::DependentGenericParamType:
    found = HasGenericParam;
    break;
  default:
    break;
  }
  for (NodePointer child : *node) found |= features(child, depth + 1);
  return found;
}

// Cheap pre-filter before demangling: an operator iOS 16 does not know, outside symbolic reference payloads.
bool mayNeedResolver(const char *name, size_t len) {
  for (size_t i = 0; i < len;) {
    unsigned char c = (unsigned char)name[i];
    if (c >= 0x01 && c <= 0x17) { i += 5; continue; }
    if (c >= 0x18 && c <= 0x1f) { i += 9; continue; }
    if (c == '$') return true;
    if (i + 1 < len) {
      char n = name[i + 1];
      if (c == 'Q' && (n == 'P' || n == 'p')) return true;
      if (c == 'Y' && (n == 'K' || n == 'A' || n == 'T' || n == 'u' || n == 'C')) return true;
    }
    i++;
  }
  return false;
}

// --------------------------------------------------------------------------------------------------- lookup

const void *systemSymbol(const std::string &name) { return dlsym(RTLD_DEFAULT, name.c_str()); }

std::string remangle(NodePointer node, Demangler &dem) {
  auto mangling = mangleNode(node, Mangle::ManglingFlavor::Default);
  return mangling.isSuccess() ? mangling.result() : std::string();
}

// The exported descriptor of a context named textually (other modules' types are referenced this way).
const ContextDescriptor *findDescriptor(NodePointer node, Demangler &dem) {
  if (!node) return nullptr;
  if (node->getKind() == Node::Kind::Type) node = node->getChild(0);
  switch (node->getKind()) {
  case Node::Kind::TypeSymbolicReference:
  case Node::Kind::ProtocolSymbolicReference:
    return (const ContextDescriptor *)node->getIndex();
  default:
    break;
  }
  bool protocol = node->getKind() == Node::Kind::Protocol;
  std::string mangled = remangle(node, dem);
  if (mangled.empty()) return nullptr;
  if (protocol && mangled.size() > 2 && mangled.back() == 'P') mangled.pop_back();
  return (const ContextDescriptor *)systemSymbol("$s" + mangled + (protocol ? "Mp" : "Mn"));
}

const ContextDescriptor *extendedContext(const ContextDescriptor *context, Demangler &dem) {
  auto extension = dyn_cast<ExtensionContextDescriptor>(context);
  if (!extension) return context;
  NodePointer node = demangleRef(dem, Demangle::makeSymbolicMangledNameStringRef(extension->ExtendedContext.get()));
  if (node && node->getKind() == Node::Kind::Type) node = node->getChild(0);
  if (node && (node->getKind() == Node::Kind::BoundGenericStructure ||
               node->getKind() == Node::Kind::BoundGenericClass || node->getKind() == Node::Kind::BoundGenericEnum))
    node = node->getChild(0);
  auto found = findDescriptor(node, dem);
  return found ? found : context;
}

void gatherCounts(const ContextDescriptor *context, std::vector<unsigned> &counts, Demangler &dem) {
  context = extendedContext(context, dem);
  if (!context->isGeneric()) return;
  const ContextDescriptor *parent = context->Parent.get();
  gatherCounts(parent, counts, dem);
  if (context->getNumGenericParams() > parent->getNumGenericParams())
    counts.push_back(context->getNumGenericParams());
}

TypeLookupErrorOr<MetadataPackOrValue> decodeName(StringRef name, const Substitution &subst,
                                                  const void *const *arguments);

// ---------------------------------------------------------------------------------------------------- builder

class Builder {
  Demangler &dem;
  const Substitution &subst;
  std::vector<std::pair<MetadataPackPointer, size_t>> expansions;
  TypeReferenceOwnership ownership;

public:
  using BuiltType = MetadataPackOrValue;
  struct BuiltTypeDecl {
    const ContextDescriptor *descriptor = nullptr;
    NodePointer node = nullptr;
    explicit operator bool() const { return descriptor || node; }
  };
  using BuiltProtocolDecl = ProtocolDescriptorRef;
  struct BuiltLayoutConstraint {
    bool operator==(BuiltLayoutConstraint) const { return true; }
    operator bool() const { return true; }
  };
  using BuiltGenericSignature = const Metadata *;
  using BuiltSubstitution = std::pair<BuiltType, BuiltType>;
  using BuiltSubstitutionMap = llvm::ArrayRef<BuiltSubstitution>;
  using BuiltGenericTypeParam = const Metadata *;
  struct BuiltRequirement {
    BuiltRequirement(RequirementKind, BuiltType, BuiltType) {}
    BuiltRequirement(RequirementKind, BuiltType, BuiltLayoutConstraint) {}
  };
  struct BuiltInverseRequirement {};
  struct BuiltSILBoxField {
    BuiltSILBoxField(BuiltType, bool) {}
  };

  Builder(Demangler &dem, const Substitution &subst) : dem(dem), subst(subst) {}
  TypeReferenceOwnership referenceOwnership() const { return ownership; }

  Mangle::ManglingFlavor getManglingFlavor() { return Mangle::ManglingFlavor::Default; }
  NodeFactory &getNodeFactory() { return dem; }
  BuiltType decodeMangledType(NodePointer node, bool forRequirement = true) {
    return Demangle::decodeMangledType(*this, node, forRequirement).getType();
  }

  BuiltTypeDecl createTypeDecl(NodePointer node, bool &typeAlias) const {
    return BuiltTypeDecl{findDescriptor(node, dem), node};
  }

  BuiltProtocolDecl createProtocolDecl(NodePointer node) const {
    if (node->getKind() == Node::Kind::ObjectiveCProtocolSymbolicReference) {
      auto ref = (const RelativeDirectPointer<Protocol *, false> *)node->getIndex();
      return ProtocolDescriptorRef::forObjC(*ref->get());
    }
    if (auto descriptor = dyn_cast_or_null<ProtocolDescriptor>(findDescriptor(node, dem)))
      return ProtocolDescriptorRef::forSwift(descriptor);
    auto mangling = mangleNodeAsObjcCString(node, dem);
    if (mangling.isSuccess())
      if (auto protocol = objc_getProtocol(mangling.result())) return ProtocolDescriptorRef::forObjC(protocol);
    return ProtocolDescriptorRef();
  }

  BuiltProtocolDecl createObjCProtocolDecl(const std::string &name) const {
    return ProtocolDescriptorRef::forObjC(objc_getProtocol(name.c_str()));
  }

  TypeLookupErrorOr<BuiltType> createObjCClassType(const std::string &name) const {
    auto cls = objc_getClass(name.c_str());
    if (!cls) return TypeLookupError("no Objective-C class");
    return BuiltType(swift_getObjCClassMetadata((const ClassMetadata *)cls));
  }
  TypeLookupErrorOr<BuiltType> createBoundGenericObjCClassType(const std::string &name,
                                                               llvm::ArrayRef<BuiltType>) const {
    return createObjCClassType(name);
  }

  // _gatherWrittenGenericParameters, without the same-type reconstruction (no iOS 27 pack type needs it).
  static bool writtenArguments(const Metadata *parent, std::vector<BuiltType> &out) {
    auto description = parent->getTypeContextDescriptor();
    if (!description || !description->getGenericContext()) return true;
    auto generics = description->getGenericContext();
    auto keys = reinterpret_cast<const void *const *>(parent->getGenericArgs()) +
                generics->getGenericPackShapeHeader().NumShapeClasses;
    for (const auto &param : generics->getGenericParams()) {
      if (!param.hasKeyArgument()) return false;
      out.push_back(BuiltType(*keys++));
    }
    return true;
  }

  // _gatherGenericParameters + _checkGenericRequirements: the key arguments of `context` for the written `args`.
  TypeLookupErrorOr<BuiltType> keyArguments(const ContextDescriptor *context, llvm::ArrayRef<BuiltType> args,
                                            const Metadata *parent, std::vector<const void *> &keys) const {
    std::vector<unsigned> counts;
    gatherCounts(context, counts, dem);
    if (counts.empty()) return BuiltType(intptr_t(1));
    auto generics = context->getGenericContext();
    if (!generics) return TypeLookupError("context has no generic signature");

    std::vector<BuiltType> written;
    if (parent && args.size() < counts.back() && !writtenArguments(parent, written))
      return TypeLookupError("parent has non-key generic parameters");
    written.insert(written.end(), args.begin(), args.end());

    auto params = generics->getGenericParams();
    if (written.size() != params.size()) return TypeLookupError("generic argument count mismatch");

    keys.resize(generics->getGenericPackShapeHeader().NumShapeClasses);
    auto shapes = generics->getGenericPackShapeDescriptors();
    unsigned pack = 0;
    for (unsigned i = 0; i < params.size(); i++) {
      if (!params[i].hasKeyArgument()) continue;
      BuiltType arg = written[i];
      if (params[i].getKind() == GenericParamKind::TypePack) {
        if (!arg.isMetadataPack()) return TypeLookupError("expected a metadata pack argument");
        auto value = arg.getMetadataPack();
        keys[shapes[pack].ShapeClass] = reinterpret_cast<const void *>(value.getNumElements());
        keys.push_back(value.getPointer());
        pack++;
      } else {
        if (params[i].getKind() == GenericParamKind::Type && !arg.isMetadata())
          return TypeLookupError("expected a type argument");
        keys.push_back(arg.Ptr);
      }
    }

    WrittenSubstitution substitution;
    substitution.args = &written;
    substitution.counts = &counts;
    for (const auto &req : generics->getGenericRequirements()) {
      // Only conformance requirements add key arguments; the rest were checked by the compiler.
      if (req.getFlags().getKind() != GenericRequirementKind::Protocol || !req.getFlags().hasKeyArgument())
        continue;
      auto protocol = req.getProtocol().getSwiftProtocol();
      auto subject = decodeName(req.getParam(), substitution, keys.data());
      if (subject.isError()) return *subject.getError();
      BuiltType type = subject.getType();
      if (req.getFlags().isPackRequirement()) {
        if (!type.isMetadataPack()) return TypeLookupError("pack requirement on a non-pack");
        auto elements = type.getMetadataPack();
        std::vector<const WitnessTable *> tables;
        for (size_t i = 0; i < elements.getNumElements(); i++) {
          auto table = swift_conformsToProtocol(elements.getElements()[i], protocol);
          if (!table) return TypeLookupError("a pack element lacks a required conformance");
          tables.push_back(table);
        }
        keys.push_back(swift_allocateWitnessTablePack(tables.data(), tables.size()));
      } else {
        if (!type.isMetadata()) return TypeLookupError("requirement on a pack");
        auto table = swift_conformsToProtocol(type.getMetadata(), protocol);
        if (!table) return TypeLookupError("missing required conformance");
        keys.push_back(table);
      }
    }
    if (generics->getGenericContextHeader().getNumArguments() != keys.size())
      return TypeLookupError("key argument count mismatch");
    return BuiltType(intptr_t(1));
  }

  TypeLookupErrorOr<BuiltType> createBoundGenericType(BuiltTypeDecl decl, llvm::ArrayRef<BuiltType> args,
                                                      BuiltType parent) const {
    if (!decl.descriptor) {
      // Imported C types have no exported descriptor; the system runtime finds them by name.
      if (args.empty() && !parent) {
        std::string name = remangle(decl.node, dem);
        if (auto type = swift_getTypeByMangledNameInContext(name.data(), name.size(), nullptr, nullptr))
          return BuiltType(type);
      }
      return TypeLookupError("unknown nominal type");
    }
    if (auto protocol = dyn_cast<ProtocolDescriptor>(decl.descriptor)) {
      auto ref = ProtocolDescriptorRef::forSwift(protocol);
      return BuiltType(swift_getExistentialTypeMetadata(protocol->getProtocolContextDescriptorFlags().getClassConstraint(),
                                                        nullptr, 1, &ref));
    }
    auto type = dyn_cast<TypeContextDescriptor>(decl.descriptor);
    if (!type || !parent.isMetadataOrNull()) return TypeLookupError("unsupported nominal type");
    std::vector<const void *> keys;
    auto gathered = keyArguments(type, args, parent.getMetadataOrNull(), keys);
    if (gathered.isError()) return *gathered.getError();
    auto accessor = type->getAccessFunction();
    if (!accessor) return TypeLookupError("type has no accessor");
    return BuiltType(accessor(MetadataState::Abstract, llvm::ArrayRef<const void *>(keys.data(), keys.size())).Value);
  }

  TypeLookupErrorOr<BuiltType> createNominalType(BuiltTypeDecl decl, BuiltType parent) const {
    return createBoundGenericType(decl, {}, parent);
  }
  TypeLookupErrorOr<BuiltType> createTypeAliasType(BuiltTypeDecl decl, BuiltType parent) const {
    return createNominalType(decl, parent);
  }
  std::optional<bool> isValueGenericParameter(BuiltTypeDecl decl, unsigned index) const {
    auto type = dyn_cast_or_null<TypeContextDescriptor>(decl.descriptor);
    if (!type || !type->isGeneric()) return std::nullopt;
    auto parent = type->Parent.get();
    auto params = type->getGenericContext()->getGenericParams().slice(parent ? parent->getNumGenericParams() : 0);
    if (index >= params.size()) return std::nullopt;
    return params[index].getKind() == GenericParamKind::Value;
  }

  TypeLookupErrorOr<BuiltType> resolveOpaqueType(NodePointer node,
                                                 llvm::ArrayRef<llvm::ArrayRef<BuiltType>> genericArgs,
                                                 unsigned ordinal) {
    if (node->getKind() != Node::Kind::OpaqueTypeDescriptorSymbolicReference) return BuiltType();
    auto descriptor = (const ContextDescriptor *)node->getIndex();
    std::vector<BuiltType> args;
    for (auto level : genericArgs) args.insert(args.end(), level.begin(), level.end());
    std::vector<const void *> keys;
    auto gathered = keyArguments(descriptor->Parent.get(), args, nullptr, keys);
    if (gathered.isError()) return *gathered.getError();
    return BuiltType(swift_getOpaqueTypeMetadata(MetadataState::Complete, keys.data(), descriptor, ordinal).Value);
  }

  TypeLookupErrorOr<BuiltType> createSymbolicExtendedExistentialType(NodePointer shapeNode,
                                                                     llvm::ArrayRef<BuiltType> genArgs) const {
    const ExtendedExistentialTypeShape *shape;
    if (shapeNode->getKind() == Node::Kind::UniqueExtendedExistentialTypeShapeSymbolicReference)
      shape = reinterpret_cast<const ExtendedExistentialTypeShape *>(shapeNode->getIndex());
    else
      shape = swift_getExtendedExistentialTypeShape(
          reinterpret_cast<const NonUniqueExtendedExistentialTypeShape *>(shapeNode->getIndex()));
    auto signature = shape->getGeneralizationSignature();
    if (genArgs.size() != signature.getParams().size()) return TypeLookupError("existential argument count");
    std::vector<const void *> keys;
    for (auto arg : genArgs) {
      if (!arg.isMetadata()) return TypeLookupError("pack argument to an existential");
      keys.push_back(arg.getMetadata());
    }
    for (const auto &req : signature.getRequirements()) {
      if (req.getFlags().getKind() == GenericRequirementKind::Protocol && req.getFlags().hasKeyArgument())
        return TypeLookupError("existential with conformance arguments");
    }
    return BuiltType(swift_getExtendedExistentialTypeMetadata_unique(shape, keys.data()));
  }

  TypeLookupErrorOr<BuiltType> createBuiltinType(StringRef, StringRef mangledName) const {
    // `$s<name>N` is the full metadata (value witness pointer first).
    auto full = (const void *const *)systemSymbol("$s" + mangledName.str() + "N");
    if (!full) return TypeLookupError("unknown builtin type");
    return BuiltType((const void *)(full + 1));
  }

  TypeLookupErrorOr<BuiltType> createMetatypeType(
      BuiltType instance, std::optional<ImplMetatypeRepresentation> = std::nullopt) const {
    if (!instance.isMetadata()) return TypeLookupError("metatype of a pack");
    return BuiltType(swift_getMetatypeMetadata(instance.getMetadata()));
  }
  TypeLookupErrorOr<BuiltType> createExistentialMetatypeType(
      BuiltType instance, std::optional<ImplMetatypeRepresentation> = std::nullopt) const {
    if (!instance.isMetadata()) return TypeLookupError("existential metatype of a pack");
    return BuiltType(swift_getExistentialMetatypeMetadata(instance.getMetadata()));
  }

  TypeLookupErrorOr<BuiltType> createProtocolCompositionType(llvm::ArrayRef<BuiltProtocolDecl> protocols,
                                                             BuiltType superclass, bool isClassBound,
                                                             bool forRequirement = true) const {
    ProtocolClassConstraint constraint = ProtocolClassConstraint::Any;
    if (isClassBound || superclass) constraint = ProtocolClassConstraint::Class;
    for (auto protocol : protocols) {
      if (!protocol) return TypeLookupError("unknown protocol");
      if (protocol.getClassConstraint() == ProtocolClassConstraint::Class)
        constraint = ProtocolClassConstraint::Class;
    }
    if (!superclass.isMetadataOrNull()) return TypeLookupError("pack superclass");
    return BuiltType(swift_getExistentialTypeMetadata(constraint, superclass.getMetadataOrNull(), protocols.size(),
                                                      protocols.data()));
  }

  TypeLookupErrorOr<BuiltType> createConstrainedExistentialType(BuiltType, llvm::ArrayRef<BuiltRequirement>,
                                                                llvm::ArrayRef<BuiltInverseRequirement>) const {
    return BuiltType();
  }
  TypeLookupErrorOr<BuiltType> createDynamicSelfType(BuiltType) const { return BuiltType(); }
  void pushGenericParams(llvm::ArrayRef<std::pair<unsigned, unsigned>>) {}
  void popGenericParams() {}

  BuiltType createGenericTypeParameterType(unsigned depth, unsigned index) const {
    BuiltType type = subst.get(depth, index);
    if (!expansions.empty() && type.isMetadataPack()) {
      auto pack = type.getMetadataPack();
      size_t element = expansions.back().second;
      if (element >= pack.getNumElements()) return BuiltType();
      return BuiltType(pack.getElements()[element]);
    }
    return type;
  }

  TypeLookupErrorOr<BuiltType> createFunctionType(llvm::ArrayRef<FunctionParam<BuiltType>> params, BuiltType result,
                                                  FunctionTypeFlags flags, ExtendedFunctionTypeFlags extFlags,
                                                  FunctionMetadataDifferentiabilityKind diffKind,
                                                  BuiltType globalActor, BuiltType thrownError) const {
    if (!result.isMetadata()) return TypeLookupError("pack result");
    std::vector<const Metadata *> types;
    std::vector<uint32_t> paramFlags;
    for (const auto &param : params) {
      if (!param.getType().isMetadata()) return TypeLookupError("pack parameter");
      types.push_back(param.getType().getMetadata());
      if (flags.hasParameterFlags()) paramFlags.push_back(param.getFlags().getIntValue());
    }
    if (globalActor) flags = flags.withGlobalActor(true);
    // The same mapping compiled code gets on this OS (compat.c's swift_getExtendedFunctionTypeMetadata: typed
    // errors and other extended flags are dropped), so a name and a compiler-built type give the same metadata.
    const uint32_t *flagWords = flags.hasParameterFlags() ? paramFlags.data() : nullptr;
    if (globalActor)
      return BuiltType(swift_getFunctionTypeMetadataGlobalActor(flags, diffKind, types.data(), flagWords,
                                                                result.getMetadata(), globalActor.getMetadata()));
    if (diffKind.isDifferentiable())
      return BuiltType(swift_getFunctionTypeMetadataDifferentiable(flags, diffKind, types.data(), flagWords,
                                                                   result.getMetadata()));
    return BuiltType(swift_getFunctionTypeMetadata(flags, types.data(), flagWords, result.getMetadata()));
  }

  TypeLookupErrorOr<BuiltType> createImplFunctionType(
      ImplParameterConvention, ImplCoroutineKind, llvm::ArrayRef<ImplFunctionParam<BuiltType>>,
      llvm::ArrayRef<ImplFunctionYield<BuiltType>>, llvm::ArrayRef<ImplFunctionResult<BuiltType>>,
      std::optional<ImplFunctionResult<BuiltType>>, ImplFunctionTypeFlags) {
    return BuiltType();
  }

  TypeLookupErrorOr<BuiltType> createTupleType(llvm::ArrayRef<BuiltType> elements,
                                               llvm::ArrayRef<StringRef> labels) const {
    if (elements.size() == 1 && labels[0].empty()) return elements[0];
    std::vector<const Metadata *> types;
    for (auto element : elements) {
      if (!element.isMetadata()) return TypeLookupError("pack tuple element");
      types.push_back(element.getMetadata());
    }
    std::string joined;
    for (size_t i = 0; i < labels.size(); i++) {
      if (labels[i].empty()) {
        if (!joined.empty()) joined += ' ';
        continue;
      }
      if (joined.empty()) joined.append(i, ' ');
      joined += labels[i].str();
      joined += ' ';
    }
    auto flags = TupleTypeFlags().withNumElements(types.size());
    if (!joined.empty()) flags = flags.withNonConstantLabels(true);
    return BuiltType(swift_getTupleTypeMetadata(MetadataState::Abstract, flags, types.data(),
                                                joined.empty() ? nullptr : joined.c_str(), nullptr)
                         .Value);
  }

  TypeLookupErrorOr<BuiltType> createPackType(llvm::ArrayRef<BuiltType> elements) const {
    std::vector<const Metadata *> types;
    for (auto element : elements) {
      if (!element.isMetadata()) return TypeLookupError("nested metadata pack");
      types.push_back(element.getMetadata());
    }
    return BuiltType(MetadataPackPointer(swift_allocateMetadataPack(types.data(), types.size())));
  }
  TypeLookupErrorOr<BuiltType> createSILPackType(llvm::ArrayRef<BuiltType>, bool) const { return BuiltType(); }

  size_t beginPackExpansion(BuiltType count) {
    // A count that is not a pack cannot be expanded; zero elements is the only safe answer.
    MetadataPackPointer pack = count.isMetadataPack() ? count.getMetadataPack() : MetadataPackPointer();
    expansions.emplace_back(pack, 0);
    return count.isMetadataPack() ? pack.getNumElements() : 0;
  }
  void advancePackExpansion(size_t index) { expansions.back().second = index; }
  BuiltType createExpandedPackElement(BuiltType pattern) { return pattern; }
  void endPackExpansion() { expansions.pop_back(); }

  TypeLookupErrorOr<BuiltType> createDependentMemberType(StringRef, BuiltType) const {
    return TypeLookupError("dependent member type without a protocol");
  }
  TypeLookupErrorOr<BuiltType> createDependentMemberType(StringRef name, BuiltType base,
                                                         BuiltProtocolDecl protocolRef) const {
    if (!protocolRef || protocolRef.isObjC()) return TypeLookupError("member of an unknown protocol");
    auto protocol = protocolRef.getSwiftProtocol();
    const char *names = protocol->AssociatedTypeNames.get();
    if (!names) return TypeLookupError("protocol has no associated types");
    unsigned wanted = 0;
    for (StringRef rest(names);; wanted++) {
      size_t space = rest.find(' ');
      if (rest.substr(0, space) == name) break;
      if (space == StringRef::npos) return TypeLookupError("no such associated type");
      rest = rest.substr(space + 1);
    }
    const ProtocolRequirement *requirement = nullptr;
    for (const auto &req : protocol->getRequirements())
      if (req.Flags.getKind() == ProtocolRequirementFlags::Kind::AssociatedTypeAccessFunction && !wanted--) {
        requirement = &req;
        break;
      }
    if (!requirement) return TypeLookupError("associated type requirement missing");

    auto project = [&](const Metadata *type) -> const Metadata * {
      auto table = swift_conformsToProtocol(type, protocol);
      if (!table) return nullptr;
      return swift_getAssociatedTypeWitness(MetadataState::Abstract, const_cast<WitnessTable *>(table), type,
                                            protocol->getRequirementBaseDescriptor(), requirement)
          .Value;
    };
    if (base.isMetadata()) return BuiltType(project(base.getMetadata()));
    if (!base.isMetadataPack()) return TypeLookupError("member of a NULL type");
    auto pack = base.getMetadataPack();
    std::vector<const Metadata *> types;
    for (size_t i = 0; i < pack.getNumElements(); i++) {
      auto type = project(pack.getElements()[i]);
      if (!type) return TypeLookupError("a pack element lacks the conformance");
      types.push_back(type);
    }
    return BuiltType(MetadataPackPointer(swift_allocateMetadataPack(types.data(), types.size())));
  }

#define REF_STORAGE(Name, ...)                                                                                        \
  TypeLookupErrorOr<BuiltType> create##Name##StorageType(BuiltType base) {                                            \
    ownership.set##Name();                                                                                            \
    return base;                                                                                                      \
  }
#include "swift/AST/ReferenceStorage.def"

  TypeLookupErrorOr<BuiltType> createSILBoxType(BuiltType) const { return BuiltType(); }
  BuiltLayoutConstraint getLayoutConstraint(LayoutConstraintKind) { return {}; }
  BuiltLayoutConstraint getLayoutConstraintWithSizeAlign(LayoutConstraintKind, unsigned, unsigned) { return {}; }
  BuiltInverseRequirement createInverseRequirement(BuiltType, InvertibleProtocolKind) { return {}; }
  TypeLookupErrorOr<BuiltType> createSILBoxTypeWithLayout(llvm::ArrayRef<BuiltSILBoxField>,
                                                          llvm::ArrayRef<BuiltSubstitution>,
                                                          llvm::ArrayRef<BuiltRequirement>,
                                                          llvm::ArrayRef<BuiltInverseRequirement>) const {
    return BuiltType();
  }
  bool isExistential(BuiltType) { return true; }
  TypeLookupErrorOr<BuiltType> createOptionalType(BuiltType) { return BuiltType(); }
  TypeLookupErrorOr<BuiltType> createArrayType(BuiltType) { return BuiltType(); }
  TypeLookupErrorOr<BuiltType> createInlineArrayType(BuiltType, BuiltType) { return BuiltType(); }
  TypeLookupErrorOr<BuiltType> createDictionaryType(BuiltType, BuiltType) { return BuiltType(); }
  TypeLookupErrorOr<BuiltType> createIntegerType(intptr_t value) {
    return TypeLookupErrorOr<BuiltType>(BuiltType(value), /*ignoreValueCheck*/ true);
  }
  TypeLookupErrorOr<BuiltType> createNegativeIntegerType(intptr_t value) { return BuiltType(value); }
  TypeLookupErrorOr<BuiltType> createBuiltinFixedArrayType(BuiltType, BuiltType) { return BuiltType(); }
  TypeLookupErrorOr<BuiltType> createBuiltinBorrowType(BuiltType) { return BuiltType(); }
};

// A mangled name from a generic requirement: a type, or a pack.
TypeLookupErrorOr<MetadataPackOrValue> decodeName(StringRef name, const Substitution &subst,
                                                  const void *const *) {
  Demangler dem;
  NodePointer node = demangleRef(dem, name);
  if (!node) return TypeLookupError("cannot demangle a requirement subject");
  Builder builder(dem, subst);
  return Demangle::decodeMangledType(builder, node, /*forRequirement*/ false);
}

// -------------------------------------------------------------------------------------- the caller's context

bool readable(const void *address, void *out, size_t size) {
  vm_size_t got = 0;
  return vm_read_overwrite(mach_task_self(), (vm_address_t)address, size, (vm_address_t)out, &got) == KERN_SUCCESS &&
         got == size;
}

// The std::function's lambda captures a pointer to the runtime's SubstGenericParametersFromMetadata
// {uint32 kind, context descriptor, generic arguments}. That is what both ordinary lookups and the requirement check
// of a conditional conformance pass (the latter with an unrelated argument vector). Other captures fail these tests.
// Returns the arguments if the context is pack-generic.
const ContextDescriptor *packContext(const void *callback, const void *const *&args) {
  if (!callback) return nullptr;
  auto function = *(const char *const *)((const char *)callback + 0x18);   // std::function::__f_
  if (!function) return nullptr;
  auto capture = *(const void *const *)(function + 8);
  struct Source { uint32_t kind, pad; const ContextDescriptor *context; const void *const *args; } source;
  // The runtime's substitution objects are locals; anything else is not one (and needs no syscall to rule out).
  auto top = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
  auto address = (uintptr_t)capture;
  if ((address & 7) || address < top - pthread_get_stacksize_np(pthread_self()) || address > top - sizeof source)
    return nullptr;
  memcpy(&source, capture, sizeof source);
  if (source.kind != 0 || !source.context || ((uintptr_t)source.context & 3) || !source.args) return nullptr;
  uint32_t flags = 0;
  if (!readable(source.context, &flags, 4) || !(flags & 0x80)) return nullptr;   // isGeneric
  auto kind = (ContextDescriptorKind)(flags & 0x1f);
  if (kind != ContextDescriptorKind::Class && kind != ContextDescriptorKind::Struct &&
      kind != ContextDescriptorKind::Enum && kind != ContextDescriptorKind::OpaqueType)
    return nullptr;
  auto generics = source.context->getGenericContext();
  if (!generics || !generics->getGenericContextHeader().Flags.hasTypePacks()) return nullptr;
  args = source.args;
  return source.context;
}

// ------------------------------------------------------------------------------------- pack conditional conformance

// iOS 16 checks `repeat each T: P` as if it were `T: P`: it resolves the requirement's subject (here, to the pack
// pointer, whose low bit is set; metadata is always aligned) and asks for its conformance. Answer with the witness
// table pack the conditional conformance expects.
const WitnessTable *(*originalConformsToProtocol)(const Metadata *, const void *);

const WitnessTable *conformsToProtocol(const Metadata *type, const void *protocol) {
  if (!((uintptr_t)type & 1)) return originalConformsToProtocol(type, protocol);
  auto pack = MetadataPackPointer(reinterpret_cast<const Metadata *const *>((uintptr_t)type & ~(uintptr_t)1));
  std::vector<const WitnessTable *> tables;
  for (size_t i = 0, e = reinterpret_cast<const size_t *>(pack.getElements())[-1]; i < e; ++i) {
    auto table = swift_conformsToProtocol(pack.getElements()[i], protocol);
    if (!table) return nullptr;
    tables.push_back(table);
  }
  return reinterpret_cast<const WitnessTable *>(swift_allocateWitnessTablePack(tables.data(), tables.size()));
}

// ------------------------------------------------------------------------------------------------- opaque types

// What `some View` stands for in a variadic type or function, and its conformance to View. iOS 16 expects their names right
// behind the generic requirements, where Swift 5.9 puts the shapes of the packs.
SWIFT_CC(swift) MetadataResponse (*originalGetOpaqueTypeMetadata)(MetadataRequest, const void *const *, const void *, unsigned);

SWIFT_CC(swift) MetadataResponse getOpaqueTypeMetadata(MetadataRequest request, const void *const *arguments,
                                                       const void *descriptor, unsigned index) {
  auto opaque = static_cast<const OpaqueTypeDescriptor *>(descriptor);
  if (!opaque || !opaque->isGeneric() || !opaque->getGenericContextHeader().Flags.getIntValue())
    return originalGetOpaqueTypeMetadata(request, arguments, descriptor, index);
  StringRef name = opaque->getUnderlyingTypeArgument(index);
  if (name.size() == 6 && name[0] == '\xff' && name[1] == 9) {     // a function that returns it: a witness table's always is one
    int32_t offset;
    memcpy(&offset, name.data() + 2, sizeof offset);
    auto accessor = (const Metadata *(*)(const void *const *))(name.data() + 2 + offset);
    return MetadataResponse{accessor(arguments), MetadataState::Complete};
  }
  PackContextSubstitution context;
  context.setup(opaque, arguments);
  auto type = decodeName(name, context, arguments);
  if (!type.isError() && type.getType().isMetadata()) return swift_checkMetadataState(request, type.getType().getMetadata());
  char *reason = type.isError() ? type.getError()->copyErrorString() : nullptr;
  os_log_error(OS_LOG_DEFAULT, "encore: cannot resolve opaque type %u: %{public}s", index, reason ? reason : "a pack");
  if (reason) type.getError()->freeErrorString(reason);
  return MetadataResponse{nullptr, MetadataState::Complete};
}

} // namespace

struct encore_type_lookup {   // TypeLookupErrorOr<TypeInfo> as iOS 16 returns it
  const Metadata *metadata;
  size_t state;
  uint64_t ownership;         // TypeReferenceOwnership (one byte)
  uint64_t tag;               // 0 = TypeInfo, 1 = TypeLookupError
};

namespace {

// Apps name ResolverSpecificationBuilder<P>.Specification<P, each R> in type names (associated and opaque types of a
// `resolvers` getter). EncoreApps16's stand-in for it is not generic: a reference to its descriptor, any arguments, "G".
bool appIntentsSpecification(size_t request, const char *name, size_t len, encore_type_lookup *result) {
  if (len < 7 || (name[0] != 1 && name[0] != 2) || name[5] != 'y' || name[len - 1] != 'G') return false;
  int32_t offset;
  memcpy(&offset, name + 1, sizeof offset);
  auto target = (const void *)(name + 1 + offset);
  if (name[0] == 2) target = *(const void *const *)target;
  if (target != &specificationDescriptor) return false;
  *result = {specificationMetadata(MetadataRequest(request)).Value, 0, 0, 0};
  return true;
}

int resolveTypeName(size_t request, const char *name, size_t len, const void *const *args,
                    const void *substitution, int systemFailed, encore_type_lookup *result) {
  if (!name || !len) return 0;
  if (appIntentsSpecification(request, name, len, result)) return 1;
  const void *const *contextArguments = nullptr;
  const ContextDescriptor *packs = packContext(substitution, contextArguments);
  if (!packs && !systemFailed && !mayNeedResolver(name, len)) return 0;

  Demangler dem;
  NodePointer node = demangleRef(dem, StringRef(name, len));
  unsigned found = features(node);
  if (systemFailed ? !node : !(found & NeedsResolver) && !(packs && (found & HasGenericParam))) return 0;

  CallerSubstitution caller;
  caller.callback = (const std::function<const Metadata *(unsigned, unsigned)> *)substitution;
  PackContextSubstitution context;
  if (packs) context.setup(packs, contextArguments);
  const Substitution *substitutions = &caller;
  if (packs) substitutions = &context;
  Builder builder(dem, *substitutions);
  auto type = Demangle::decodeMangledType(builder, node, /*forRequirement*/ false, /*allowValue*/ false);

  // A requirement check of a conditional conformance asks for the pack itself (see conformsToProtocol above).
  bool isPack = !type.isError() && packs && !(found & NeedsResolver) && type.getType().isMetadataPack();
  if (isPack) {
    *result = {reinterpret_cast<const Metadata *>(type.getType().Ptr), 0, 0, 0};
    return 1;
  }
  if (type.isError() || !type.getType() || !type.getType().isMetadata()) {
    char *reason = type.isError() ? type.getError()->copyErrorString() : nullptr;
    os_log_error(OS_LOG_DEFAULT, "encore: cannot resolve type name (len %zu): %{public}s", len,
                 reason ? reason : "no type");
    if (reason) type.getError()->freeErrorString(reason);
    return 0;   // the system runtime reports it its usual way
  }
  MetadataResponse response = swift_checkMetadataState(MetadataRequest(request), type.getType().getMetadata());
  result->metadata = response.Value;
  result->state = (size_t)response.State;
  result->ownership = 0;
  TypeReferenceOwnership ownership = builder.referenceOwnership();
  memcpy(&result->ownership, &ownership, sizeof ownership);
  result->tag = 0;
  return 1;
}

// ------------------------------------------------------------------------------------------------- installation

// Parts of EncoreApps16 that it does not export, but its symbol table names them.
struct Official {
  void *reader = nullptr, *generic = nullptr, *originalGeneric = nullptr;
  Official() {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
      const char *path = _dyld_get_image_name(i), *leaf = path ? strrchr(path, '/') : nullptr;
      if (!leaf || strcmp(leaf, "/EncoreApps16.dylib")) continue;
      search((const mach_header_64 *)_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
      break;
    }
  }
  void search(const mach_header_64 *header, intptr_t slide) {
    const symtab_command *table = nullptr;
    const segment_command_64 *linkedit = nullptr;
    auto at = (const char *)(header + 1);
    for (uint32_t c = 0; c < header->ncmds; c++, at += ((const load_command *)at)->cmdsize) {
      if (((const load_command *)at)->cmd == LC_SYMTAB) table = (const symtab_command *)at;
      auto segment = (const segment_command_64 *)at;
      if (segment->cmd == LC_SEGMENT_64 && !strcmp(segment->segname, SEG_LINKEDIT)) linkedit = segment;
    }
    if (!table || !linkedit) return;
    auto base = (const char *)(linkedit->vmaddr + slide - linkedit->fileoff);
    auto symbols = (const nlist_64 *)(base + table->symoff);
    for (uint32_t s = 0; s < table->nsyms; s++) {
      if ((symbols[s].n_type & (N_STAB | N_TYPE)) != N_SECT) continue;
      const char *name = base + table->stroff + symbols[s].n_un.n_strx;
      auto address = (void *)(symbols[s].n_value + slide);
      if (!strcmp(name, "_encore_resolve_type_name")) reader = address;
      else if (strncmp(name, "__ZN12_GLOBAL__N_1", 18)) continue;      // those of packs.cpp are in an anonymous namespace
      else if (strstr(name, "24hookedGetGenericMetadataE")) generic = address;
      else if (strstr(name, "26originalGetGenericMetadataE")) originalGeneric = address;
    }
  }
};

// swift_getGenericMetadata is only a few instructions that end in a branch to the function itself, which the runtime's own
// callers use directly: on an A11 just the branch, from the A12 on first a check of the third argument (`mov x16, x2`).
void *behindEntry(void *entry) {
  auto code = (const uint32_t *)entry;
  if (!code || (code[0] != 0xaa0203f0 && (code[0] & 0xfc000000) != 0x14000000)) return entry;
  for (int i = 0; i < 12; i++)
    if ((code[i] & 0xfc000000) == 0x14000000) return (void *)(code + i + (int32_t(code[i] << 6) >> 6));
  return nullptr;
}

// ------------------------------------------------------------------------------------- the names of classes in Objective-C

// Can iOS 16 spell this type? Not one that has a pack, an integer argument or `any P<X>` somewhere in it.
bool hasOldName(const Metadata *type) {
  if (!type) return false;
  switch (type->getKind()) {
  case MetadataKind::Class:
  case MetadataKind::Struct:
  case MetadataKind::Enum:
  case MetadataKind::Optional:
  case MetadataKind::ForeignClass: {
    auto description = type->getTypeContextDescriptor();
    auto generics = description ? description->getGenericContext() : nullptr;
    if (!generics) return true;
    for (const auto &param : generics->getGenericParams())
      if (param.getKind() != GenericParamKind::Type) return false;
    auto argument = type->getGenericArgs();
    for (const auto &param : generics->getGenericParams())
      if (param.hasKeyArgument() && !hasOldName(*argument++)) return false;
    return true;
  }
  case MetadataKind::Tuple: {
    auto tuple = cast<TupleTypeMetadata>(type);
    for (size_t i = 0; i < tuple->NumElements; i++)
      if (!hasOldName(tuple->getElement(unsigned(i)).Type)) return false;
    return true;
  }
  case MetadataKind::Function: {
    auto function = cast<FunctionTypeMetadata>(type);
    for (size_t i = 0; i < function->getNumParameters(); i++)
      if (!hasOldName(function->getParameter(unsigned(i)))) return false;
    return hasOldName(function->ResultType);
  }
  case MetadataKind::Metatype:
    return hasOldName(cast<MetatypeMetadata>(type)->InstanceType);
  case MetadataKind::ExistentialMetatype:
    return hasOldName(cast<ExistentialMetatypeMetadata>(type)->InstanceType);
  case MetadataKind::Existential: {
    auto superclass = cast<ExistentialTypeMetadata>(type)->getSuperclassConstraint();
    return !superclass || hasOldName(superclass);
  }
  case MetadataKind::ObjCClassWrapper:
  case MetadataKind::Opaque:
    return true;
  default:
    return false;
  }
}

// Objective-C asks for the name of a generic class when somebody wants to know it, as UIKit does for every view controller that gets
// its view. iOS 16 crashes when it cannot spell it. Later systems then make a name from the address, and so does this.
objc_hook_lazyClassNamer systemNameForObjectiveC;
const char *nameForObjectiveC(Class theClass) {
  auto type = reinterpret_cast<const ClassMetadata *>(theClass);
  if (!type->isTypeMetadata() || hasOldName(type)) return systemNameForObjectiveC(theClass);
  char *name = nullptr;
  asprintf(&name, "$SwiftEmergencyPlaceholderClassName%016" PRIxPTR, reinterpret_cast<uintptr_t>(theClass));
  return name;
}

__attribute__((constructor)) void install() {
  objc_setHook_lazyClassNamer(nameForObjectiveC, &systemNameForObjectiveC);
  void *core = dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_LAZY | RTLD_NOLOAD);
  void *conforms = core ? dlsym(core, "swift_conformsToProtocol") : nullptr;
  void *generic = core ? behindEntry(dlsym(core, "swift_getGenericMetadata")) : nullptr;
  void *opaque = core ? dlsym(core, "swift_getOpaqueTypeMetadata") : nullptr;    // swift_getOpaqueTypeConformance calls it too
  void *ellekit = dlopen("@loader_path/libellekit.dylib", RTLD_LAZY);
  auto hook = ellekit ? (void (*)(void *, void *, void **))dlsym(ellekit, "MSHookFunction") : nullptr;
  Official official;
  if (!hook || !conforms || !generic || !opaque || !official.reader || !official.generic || !official.originalGeneric) {
    os_log_error(OS_LOG_DEFAULT, "encore: variadic types stay unresolved (ElleKit %d, runtime %d %d %d, EncoreApps16 %d %d %d)", !!hook,
                 !!conforms, !!generic, !!opaque, !!official.reader, !!official.generic, !!official.originalGeneric);
    return;
  }
  // EncoreApps16 would do the first itself, but it only knows ElleKit's place on jailbreaks that change /usr/lib.
  hook(generic, official.generic, (void **)official.originalGeneric);
  hook(official.reader, (void *)resolveTypeName, nullptr);
  hook(conforms, (void *)conformsToProtocol, (void **)&originalConformsToProtocol);
  hook(opaque, (void *)getOpaqueTypeMetadata, (void **)&originalGetOpaqueTypeMetadata);
}

} // namespace

// Four functions of the runtime that apps call themselves. encore-patch lets them call these instead of the system's.
static void *systemRuntime(const char *name) {
  return dlsym(dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_LAZY | RTLD_NOLOAD), name);
}

// iOS 16 keeps the arguments of a conditional conformance as it gets them. Since Swift 5.9 one can be a pack of witness
// tables on the caller's stack, which the runtime has to copy.
extern "C" __attribute__((visibility("default"))) const WitnessTable *
encoreGetWitnessTable(const ProtocolConformanceDescriptor *conformance, const Metadata *type, const void *const *arguments)
    __asm__("_swift_getWitnessTable");
const WitnessTable *encoreGetWitnessTable(const ProtocolConformanceDescriptor *conformance, const Metadata *type,
                                          const void *const *arguments) {
  static auto original = (decltype(&encoreGetWitnessTable))systemRuntime("swift_getWitnessTable");
  if (!conformance || !type || !arguments) return original(conformance, type, arguments);
  auto requirements = conformance->getConditionalRequirements();
  bool copies = false;
  for (const auto &requirement : requirements) copies |= requirement.getFlags().isPackRequirement();
  auto description = copies ? type->getTypeContextDescriptor() : nullptr;
  if (!description || description != conformance->getTypeDescriptor()) return original(conformance, type, arguments);

  PackContextSubstitution context;
  context.setup(description, reinterpret_cast<const void *const *>(type->getGenericArgs()));
  std::vector<const void *> kept;
  for (const auto &requirement : requirements) {
    if (!requirement.getFlags().hasKeyArgument()) continue;
    const void *argument = arguments[kept.size()];
    if (requirement.getFlags().isPackRequirement() && !((uintptr_t)argument & 1)) {
      auto subject = decodeName(requirement.getParam(), context, nullptr);
      if (!subject.isError() && subject.getType().isMetadataPack())
        argument = swift_allocateWitnessTablePack(static_cast<const WitnessTable *const *>(argument),
                                                  subject.getType().getMetadataPack().getNumElements());
    }
    kept.push_back(argument);
  }
  return original(conformance, type, kept.data());
}

// The last step of making a generic class. iOS 16 looks for a class's tables of methods and overrides right behind the generic
// requirements, where a variadic class has the shapes of its packs. It leaves the methods out if they are said to be static;
// this puts them in, as initClassVTable and copySuperclassMetadataToSubclass of the current runtime do. (Swift lets
// no class inherit from a variadic one.)
__attribute__((visibility("default"))) SWIFT_CC(swift) MetadataDependency
encoreInitClassMetadata(ClassMetadata *type, ClassLayoutFlags flags, size_t fields, const TypeLayout *const *fieldTypes, size_t *fieldOffsets)
    __asm__("_swift_initClassMetadata2");
SWIFT_CC(swift) MetadataDependency encoreInitClassMetadata(ClassMetadata *type, ClassLayoutFlags flags, size_t fields,
                                                           const TypeLayout *const *fieldTypes, size_t *fieldOffsets) {
  static auto original = (decltype(&encoreInitClassMetadata))systemRuntime("swift_initClassMetadata2");
  const ClassDescriptor *description = type->getDescription();
  if (!description->isGeneric() || !description->getGenericContextHeader().Flags.getIntValue() || hasStaticVTable(flags))
    return original(type, flags, fields, fieldTypes, fieldOffsets);
  auto noMethods = ClassLayoutFlags(uintptr_t(flags) | uintptr_t(ClassLayoutFlags::HasStaticVTable));
  MetadataDependency dependency = original(type, noMethods, fields, fieldTypes, fieldOffsets);
  if (dependency) return dependency;          // the runtime calls again when that type is ready

  auto words = reinterpret_cast<const void **>(type);
  auto inherited = reinterpret_cast<const void *const *>(type->Superclass);
  for (auto ancestor = type->Superclass; ancestor && ancestor->isTypeMetadata(); ancestor = ancestor->Superclass) {
    const ClassDescriptor *from = ancestor->getDescription();
    if (!from->hasVTable()) continue;
    size_t at = from->getVTableDescriptor()->getVTableOffset(from);
    memcpy(words + at, inherited + at, from->getVTableDescriptor()->VTableSize * sizeof(void *));
  }
  if (description->hasVTable()) {
    size_t at = description->getVTableDescriptor()->getVTableOffset(description);
    for (const auto &method : description->getMethodDescriptors()) words[at++] = method.getImpl();
  }
  if (description->hasOverrideTable()) {
    for (const auto &entry : description->getMethodOverrideDescriptors()) {
      auto owner = cast_or_null<ClassDescriptor>(entry.Class.get());
      const MethodDescriptor *method = entry.Method.get();
      if (!owner || !method) continue;        // not on this iOS
      words[owner->getVTableDescriptor()->getVTableOffset(owner) + (method - owner->getMethodDescriptors().data())] = entry.getImpl();
    }
  }
  return dependency;
}

// The first step of making a generic type. Behind the number of its key arguments, iOS 16 expects a number of further ones. Since Swift 5.9
// there are flags instead: 1 for packs, 2 for a type that is Copyable only sometimes, 4 for values. So iOS 16 copies that many words too many,
// over what comes behind the arguments: in a class without fields and methods of its own its metaclass, in a type that is laid out in advance
// the places of its fields. Here it gets that many words more to copy, and what belongs there is put back.
static std::vector<const void *> withFlagsAsArguments(const TypeContextDescriptor *description, const void *arguments, size_t flags) {
  auto given = static_cast<const void *const *>(arguments);
  std::vector<const void *> all(given, given + description->getGenericContextHeader().NumKeyArguments);
  all.resize(all.size() + flags, nullptr);
  return all;
}

// A word as the pattern of a type has it. What the pattern leaves out is zero.
static const void *wordOfPattern(const GenericMetadataPartialPattern *pattern, size_t word) {
  if (!pattern || word < pattern->OffsetInWords || word >= size_t(pattern->OffsetInWords) + pattern->SizeInWords) return nullptr;
  return reinterpret_cast<const void *const *>(pattern->Pattern.get())[word - pattern->OffsetInWords];
}

extern "C" __attribute__((visibility("default"))) ClassMetadata *
encoreAllocateGenericClass(const ClassDescriptor *description, const void *arguments, const GenericClassMetadataPattern *pattern)
    __asm__("_swift_allocateGenericClassMetadata");
ClassMetadata *encoreAllocateGenericClass(const ClassDescriptor *description, const void *arguments, const GenericClassMetadataPattern *pattern) {
  static auto original = (decltype(&encoreAllocateGenericClass))systemRuntime("swift_allocateGenericClassMetadata");
  size_t flags = description->getGenericContextHeader().Flags.getIntValue();
  if (!flags) return original(description, arguments, pattern);
  auto all = withFlagsAsArguments(description, arguments, flags);
  ClassMetadata *type = original(description, all.data(), pattern);

  auto words = reinterpret_cast<const void **>(type);
  auto bounds = description->getMetadataBounds();
  ptrdiff_t own = bounds.ImmediateMembersOffset / ptrdiff_t(sizeof(void *)), end = bounds.PositiveSizeInWords;
  ptrdiff_t at = ptrdiff_t(description->getGenericArgumentOffset()) + ptrdiff_t(all.size() - flags);
  for (ptrdiff_t last = at + ptrdiff_t(flags); at < last; at++) {
    if (at < end) words[at] = wordOfPattern(pattern->hasImmediateMembersPattern() ? pattern->getImmediateMembersPattern() : nullptr, size_t(at - own));
    else if (at - end == pattern->MetaclassObjectOffset + 4) words[at] = words + end + pattern->MetaclassRODataOffset;   // set by the runtime
    else words[at] = wordOfPattern(pattern->hasExtraDataPattern() ? pattern->getExtraDataPattern() : nullptr, size_t(at - end));
  }
  return type;
}

extern "C" __attribute__((visibility("default"))) ValueMetadata *
encoreAllocateGenericValue(const ValueTypeDescriptor *description, const void *arguments, const GenericValueMetadataPattern *pattern, size_t size)
    __asm__("_swift_allocateGenericValueMetadata");
ValueMetadata *encoreAllocateGenericValue(const ValueTypeDescriptor *description, const void *arguments,
                                          const GenericValueMetadataPattern *pattern, size_t size) {
  static auto original = (decltype(&encoreAllocateGenericValue))systemRuntime("swift_allocateGenericValueMetadata");
  size_t flags = description->getGenericContextHeader().Flags.getIntValue();
  if (!flags) return original(description, arguments, pattern, size);
  auto all = withFlagsAsArguments(description, arguments, flags);
  // Larger by as much, because what comes behind it in memory can be another type that another thread makes right now.
  ValueMetadata *type = original(description, all.data(), pattern, size + flags * sizeof(void *));
  auto extra = reinterpret_cast<const void **>(type + 1);
  size_t at = size_t(description->getGenericArgumentOffset()) - sizeof(ValueMetadata) / sizeof(void *) + all.size() - flags;
  for (size_t last = at + flags; at < last; at++)
    extra[at] = wordOfPattern(pattern->hasExtraDataPattern() ? pattern->getExtraDataPattern() : nullptr, at);
  return type;
}
