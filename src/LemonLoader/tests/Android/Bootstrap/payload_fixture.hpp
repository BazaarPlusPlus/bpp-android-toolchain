#pragma once
// Fake JNI, asset manager and logging around the actual payload and deployment sources.
#include <cassert>
#include <cstdarg>
#include <cstring>
#include <deque>
#include <iostream>
#include <memory>
#include <set>
#include "android_environment.cpp"
#include "android_assets.cpp"
#include "android_payload.cpp"
#include "android_deployment.cpp"
#include "android_runtime_directory.cpp"

namespace {
struct Node {
    std::string kind = "org/json/JSONObject";
    std::u16string text;
    std::map<std::string, std::string> fields;
    std::map<std::string, std::string> types;
    std::vector<Node*> children;
    std::vector<jbyte> bytes;
    std::string digest_input;
};
std::vector<std::unique_ptr<Node>> nodes;
Node* root;
Node* options;
std::map<std::string, std::string> assets;
std::string asset_bytes, error;
size_t asset_position;
int asset_reads = 0, asset_lists = 0, hashes = 0, frames = 0;
bool pending = false, missing_update = false, failed_list = false, short_read = false;
jlong update_time = 1234;
JNIEnv* current_env;
AAsset asset;
AAssetManager manager;
Node* make() { nodes.push_back(std::make_unique<Node>()); return nodes.back().get(); }
Node* node(jobject value) { return reinterpret_cast<Node*>(value); }
jobject object(Node* value) { return reinterpret_cast<jobject>(value); }
jstring text(const std::string& value) {
    auto n = make(); n->kind = "java/lang/String"; n->text.assign(value.begin(), value.end()); return reinterpret_cast<jstring>(n);
}
std::string string(jstring value) { return lemon::bootstrap::utf16_to_utf8(reinterpret_cast<const uint16_t*>(node(value)->text.data()), node(value)->text.size()); }
const char* method(jmethodID value) { return reinterpret_cast<const char*>(value); }
jboolean check(JNIEnv*) { return pending; }
jthrowable occurred(JNIEnv*) { return nullptr; }
void clear(JNIEnv*) { pending = false; }
void describe(JNIEnv*) {}
jint push(JNIEnv*, jint) { ++frames; return JNI_OK; }
jobject pop(JNIEnv*, jobject) { --frames; return nullptr; }
void delete_ref(JNIEnv*, jobject) {}
jclass find_class(JNIEnv*, const char* name) { return reinterpret_cast<jclass>(const_cast<char*>(name)); }
jclass object_class(JNIEnv*, jobject) { return find_class(nullptr, "object"); }
jmethodID get_method(JNIEnv*, jclass, const char* name, const char*) { return reinterpret_cast<jmethodID>(const_cast<char*>(name)); }
jboolean instance_of(JNIEnv*, jobject value, jclass type) { return value && node(value)->kind == reinterpret_cast<const char*>(type); }
jboolean bool_call(JNIEnv*, jobject receiver, jmethodID id, va_list args) {
    assert(std::strcmp(method(id), "has") == 0);
    const auto key = string(va_arg(args, jstring));
    return node(receiver)->fields.count(key) || (key == "deploymentFiles" && options);
}
jdouble double_call(JNIEnv*, jobject receiver, jmethodID id, va_list) {
    assert(std::strcmp(method(id), "doubleValue") == 0);
    return std::stod(string(reinterpret_cast<jstring>(receiver)));
}
jobject new_object(JNIEnv*, jclass, jmethodID, va_list) { return object(root); }
jfieldID get_field(JNIEnv*, jclass, const char*, const char*) { return reinterpret_cast<jfieldID>(1); }
jobject static_field(JNIEnv*, jclass, jfieldID) { return object(root); }
jlong long_field(JNIEnv*, jobject, jfieldID) { if (missing_update) pending = true; return update_time; }
jint get_env(JavaVM*, void** value, jint) { *value = current_env; return JNI_OK; }
jsize length(JNIEnv*, jstring value) { return node(value)->text.size(); }
const jchar* chars(JNIEnv*, jstring value, jboolean*) { return reinterpret_cast<const jchar*>(node(value)->text.data()); }
void release_chars(JNIEnv*, jstring, const jchar*) {}
jstring new_string(JNIEnv*, const jchar* value, jsize count) {
    auto n = make(); n->text.assign(reinterpret_cast<const char16_t*>(value), count); return reinterpret_cast<jstring>(n);
}
jobject object_call(JNIEnv*, jobject receiver, jmethodID id, va_list args) {
    const std::string name = method(id);
    if (name == "get") {
        const auto key = string(va_arg(args, jstring));
        if (key == "deploymentFiles" && options) return object(options);
        auto value = node(text(node(receiver)->fields.at(key)));
        const auto type = node(receiver)->types.find(key);
        value->kind = type != node(receiver)->types.end() ? type->second :
            (key == "formatVersion" ? "java/lang/Number" : "java/lang/String");
        return object(value);
    }
    if (name == "optString" || name == "getString") {
        const auto key = string(va_arg(args, jstring));
        const auto found = node(receiver)->fields.find(key);
        if (name == "optString") {
            const auto fallback = va_arg(args, jstring);
            return found == node(receiver)->fields.end() ? fallback : text(found->second);
        }
        if (found == node(receiver)->fields.end()) { pending = true; return nullptr; }
        return text(found->second);
    }
    if (name == "optJSONArray") { (void)va_arg(args, jstring); return object(options); }
    if (name == "getJSONObject") return object(node(receiver)->children.at(va_arg(args, jint)));
    if (name == "getPackageManager" || name == "getPackageInfo") return object(root);
    if (name == "list") {
        ++asset_lists;
        if (failed_list) return nullptr;
        const auto prefix = string(va_arg(args, jstring)) + '/';
        std::set<std::string> names;
        for (const auto& [path, value] : assets) {
            if (path.rfind(prefix, 0) == 0) {
                const auto remainder = path.substr(prefix.size());
                names.insert(remainder.substr(0, remainder.find('/')));
            }
        }
        auto list = make();
        for (const auto& entry : names) list->children.push_back(node(text(entry)));
        return object(list);
    }
    if (name == "digest") {
        auto result = make(); result->bytes.resize(32);
        // A stable fixture digest tests ownership comparisons, not SHA-256 itself.
        const auto value = std::hash<std::string>{}(node(receiver)->digest_input);
        for (size_t index = 0; index < 32; ++index) result->bytes[index] = static_cast<jbyte>(value >> ((index % 8) * 8));
        return object(result);
    }
    assert(false); return nullptr;
}
jobject static_call(JNIEnv*, jclass, jmethodID id, va_list) {
    assert(std::strcmp(method(id), "getInstance") == 0); ++hashes; return object(make());
}
jint int_call(JNIEnv*, jobject receiver, jmethodID id, va_list args) {
    if (std::strcmp(method(id), "length") == 0) return node(receiver)->children.size();
    assert(std::strcmp(method(id), "optInt") == 0);
    const auto key = string(va_arg(args, jstring)); const auto fallback = va_arg(args, jint);
    const auto found = node(receiver)->fields.find(key);
    return found == node(receiver)->fields.end() ? fallback : std::stoi(found->second);
}
void void_call(JNIEnv*, jobject receiver, jmethodID id, va_list args) {
    assert(std::strcmp(method(id), "update") == 0);
    auto value = node(va_arg(args, jbyteArray)); const auto start = va_arg(args, jint); const auto count = va_arg(args, jint);
    node(receiver)->digest_input.append(reinterpret_cast<const char*>(value->bytes.data()) + start, count);
}
jbyteArray new_bytes(JNIEnv*, jsize count) { auto n = make(); n->bytes.resize(count); return reinterpret_cast<jbyteArray>(n); }
void set_bytes(JNIEnv*, jbyteArray array, jsize start, jsize count, const jbyte* values) { std::copy(values, values + count, node(array)->bytes.begin() + start); }
void get_bytes(JNIEnv*, jbyteArray array, jsize start, jsize count, jbyte* values) { std::copy_n(node(array)->bytes.begin() + start, count, values); }
jsize array_length(JNIEnv*, jarray array) { return node(array)->bytes.empty() ? node(array)->children.size() : node(array)->bytes.size(); }
jobject array_element(JNIEnv*, jobjectArray array, jsize index) { return object(node(array)->children.at(index)); }
void policy(const std::string& path, const std::string& value) {
    if (!options) { options = make(); options->kind = "org/json/JSONArray"; }
    auto entry = make(); entry->fields = {{"path", path}, {"policy", value}, {"sha256", "stale"}, {"size", "-1"}};
    options->children.push_back(entry);
}
std::string read(const std::filesystem::path& path) { std::ifstream input(path, std::ios::binary); return {std::istreambuf_iterator<char>(input), {}}; }
void write(const std::filesystem::path& path, const std::string& value) { std::filesystem::create_directories(path.parent_path()); std::ofstream(path) << value; }
}
AAsset* AAssetManager_open(AAssetManager*, const char* path, int) {
    const auto found = assets.find(path); if (found == assets.end()) return nullptr;
    ++asset_reads; asset_bytes = found->second; asset_position = 0; return &asset;
}
int64_t AAsset_getLength(AAsset*) { return asset_bytes.size(); }
int64_t AAsset_getLength64(AAsset*) { return asset_bytes.size(); }
int AAsset_read(AAsset*, void* destination, size_t count) {
    const auto size = std::min(count, asset_bytes.size() - asset_position) - (short_read && count > 0 ? 1 : 0);
    std::memcpy(destination, asset_bytes.data() + asset_position, size); asset_position += size; return size;
}
void AAsset_close(AAsset*) {}
AAssetManager* AAssetManager_fromJava(JNIEnv*, jobject) { return &manager; }
namespace lemon::bootstrap {
RuntimePaths runtime_paths;
JavaVM* java_vm;
AAssetManager* asset_manager = &manager;
jobject asset_manager_object;
jobject application_class_loader;
void log_line(const std::string&) {}
void log_error(const std::string& value) { error = value; }
void configure_crash_reporting() {}
}

// Installs the fake JNI environment used by the payload parser and update-token lookup.
struct FakeJava {
    JNINativeInterface table{};
    JNIEnv env{&table};
    JNIInvokeInterface vm_table{};
    JavaVM vm{&vm_table};
    FakeJava() {
        table.ExceptionCheck = check; table.ExceptionOccurred = occurred; table.ExceptionClear = clear; table.ExceptionDescribe = describe;
        table.PushLocalFrame = push; table.PopLocalFrame = pop; table.DeleteLocalRef = delete_ref;
        table.FindClass = find_class; table.GetObjectClass = object_class; table.GetMethodID = get_method; table.GetStaticMethodID = get_method;
        table.NewObjectV = new_object; table.CallObjectMethodV = object_call; table.CallStaticObjectMethodV = static_call;
        table.CallIntMethodV = int_call; table.CallVoidMethodV = void_call;
        table.CallBooleanMethodV = bool_call; table.CallDoubleMethodV = double_call; table.IsInstanceOf = instance_of;
        table.GetStaticFieldID = get_field; table.GetFieldID = get_field; table.GetStaticObjectField = static_field; table.GetLongField = long_field;
        table.NewString = new_string; table.GetStringLength = length; table.GetStringChars = chars; table.ReleaseStringChars = release_chars;
        table.NewByteArray = new_bytes; table.SetByteArrayRegion = set_bytes; table.GetByteArrayRegion = get_bytes;
        table.GetArrayLength = array_length; table.GetObjectArrayElement = array_element;
        current_env = &env;
        vm_table.GetEnv = get_env; lemon::bootstrap::java_vm = &vm;
        root = make(); lemon::bootstrap::asset_manager_object = object(root);
    }
};
