#include <megaapi.h>
#include <chrono>
#include <future>
#include <iostream>
#include <memory>
#include <random>
#include <regex>
#include <string>

using namespace mega;
struct Request final : MegaRequestListener {
    std::promise<std::unique_ptr<MegaNode>> result;
    void onRequestFinish(MegaApi*, MegaRequest* request, MegaError* error) override {
        result.set_value(std::unique_ptr<MegaNode>(
            error->getErrorCode() == MegaError::API_OK ? request->getPublicMegaNode() : nullptr));
    }
};

// One public file per process. The parent owns stdin for the entire session.
int main() try {
    std::string url;
    if (!std::getline(std::cin, url) ||
        !std::regex_match(url, std::regex(R"(^https://mega\.nz/file/[\w-]{8}#[\w-]{43}$)"))) return 1;
    Request request;
    auto result = request.result.get_future();
    MegaApi api(nullptr, ".", "Eri/1.0");
    api.getPublicNode(url.c_str(), &request);
    if (result.wait_for(std::chrono::seconds(7)) != std::future_status::ready) return 2;
    auto node = result.get();
    if (!node || !node->isFile() || !node->getName() || node->getSize() <= 0 ||
        !std::regex_search(node->getName(),std::regex(R"(\.(mp4|m4v|webm|mkv|mov)$)",std::regex::icase))) return 3;
    api.httpServerEnableFileServer(true);
    api.httpServerEnableFolderServer(false);
    api.httpServerSetRestrictedMode(MegaApi::HTTP_SERVER_ALLOW_LAST_LOCAL_LINK);
    std::random_device rng;
    for (int i=0;i<8;++i) {
        if (!api.httpServerStart(true,49152 + int(rng()%16384))) continue;
        api.httpServerEnableSubtitlesSupport(false);
        std::unique_ptr<char[]> stream(api.httpServerGetLocalLink(node.get()));
        if (!stream) return 4;
        std::cout << "ERI_MEGA " << stream.get() << std::endl;
        std::cin.get();
        api.httpServerStop();
        return 0;
    }
    return 5;
} catch (...) { return 6; }
