/*
 * Stands in for the Vulkan loader when libplacebo and mpv are linked, and opens the real one when it is needed.
 * Linked the usual way, libmpv would not even load on a computer without a Vulkan driver.
 *
 * libplacebo asks vkGetInstanceProcAddr for all it uses; the others are what mpv calls by name. One that mpv newly
 * calls and that is missing here stops the build.
 */
#ifdef _WIN32
#define VK_USE_PLATFORM_WIN32_KHR
#include <windows.h>
#else
#define VK_USE_PLATFORM_XLIB_KHR
#include <dlfcn.h>
#endif
#include <vulkan/vulkan.h>

/* What a computer without Vulkan answers, whatever is asked. libplacebo gives up at its first question. */
static VKAPI_ATTR VkResult VKAPI_CALL unavailable(void) { return VK_ERROR_INCOMPATIBLE_DRIVER; }

static PFN_vkVoidFunction find(const char *name)
{
    /* Opening the library twice at the same time gives the same one, so this needs no lock. */
#ifdef _WIN32
    static HMODULE lib;
    if (!lib)
        lib = LoadLibraryExA("vulkan-1.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    void *function = lib ? (void *)GetProcAddress(lib, name) : NULL;
#else
    static void *lib;
    if (!lib)
        lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    void *function = lib ? dlsym(lib, name) : NULL;
#endif
    return function ? (PFN_vkVoidFunction)function : (PFN_vkVoidFunction)unavailable;
}
#define REAL(name) ((PFN_##name)find(#name))

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *name)
{
    PFN_vkVoidFunction real = find("vkGetInstanceProcAddr");
    return real == (PFN_vkVoidFunction)unavailable ? real : ((PFN_vkGetInstanceProcAddr)real)(instance, name);
}

VKAPI_ATTR VkResult VKAPI_CALL vkEnumeratePhysicalDevices(VkInstance instance, uint32_t *count, VkPhysicalDevice *devices)
{
    return REAL(vkEnumeratePhysicalDevices)(instance, count, devices);
}

VKAPI_ATTR void VKAPI_CALL vkGetPhysicalDeviceProperties2(VkPhysicalDevice device, VkPhysicalDeviceProperties2 *properties)
{
    REAL(vkGetPhysicalDeviceProperties2)(device, properties);
}

VKAPI_ATTR void VKAPI_CALL vkGetPhysicalDeviceQueueFamilyProperties2(VkPhysicalDevice device, uint32_t *count, VkQueueFamilyProperties2 *properties)
{
    REAL(vkGetPhysicalDeviceQueueFamilyProperties2)(device, count, properties);
}

#ifndef _WIN32
VKAPI_ATTR VkResult VKAPI_CALL vkCreateXlibSurfaceKHR(VkInstance instance, const VkXlibSurfaceCreateInfoKHR *info, const VkAllocationCallbacks *allocator, VkSurfaceKHR *surface)
{
    return REAL(vkCreateXlibSurfaceKHR)(instance, info, allocator, surface);
}
#endif
