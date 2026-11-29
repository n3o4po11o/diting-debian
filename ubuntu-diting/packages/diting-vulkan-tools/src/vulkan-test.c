/*
 * Does Vulkan work on this GPU, without a window, and how fast?
 *
 *     diting-vulkan-test [--gpu N]                   the checks, all of them
 *     diting-vulkan-test [--gpu N] check name...     some of them
 *     diting-vulkan-test [--gpu N] info              the device as Vulkan describes it
 *     diting-vulkan-test [--gpu N] bench [seconds] [width] [height] [iterations]
 *
 * The checks. Each is a command buffer given to the GPU and waited for (30 s
 * at most), then what came back is looked at:
 *   memory      what the CPU wrote into host memory, copied by the GPU (A -> B
 *               -> C) and read back; the copy's rate
 *   image-copy  a buffer into a tiled image and back, pixel for pixel
 *   clear       an image cleared by a render pass
 *   draw        a triangle drawn with a vertex buffer: where, in what colour,
 *               and how many pixels
 *   texture     a frame taken from a texture through a sampler, pixel for pixel
 *   compute     a compute shader filling a buffer
 *   timestamps  the GPU's clock read around a draw (timestamp queries)
 *   dmabuf      device memory exported as a dma-buf, what Wayland, cameras and
 *               video decoders share; skipped by a driver without the extension
 * Each check, and the bench, runs in a child of its own, which opens the
 * device itself: one that crashes the process (a driver's bug; llvmpipe's
 * compute does, with an illegal instruction, on this phone's CPU) is reported
 * as failed, with the signal, and the others still run. The program ends with
 * 0 when every check passed (skipped ones do not count), with 1 when one
 * failed, with 2 when Vulkan itself failed.
 *
 * info: the device, its queues, its memory, which formats can be what, the
 * extensions that matter on a phone, and whether an image can be a dma-buf.
 *
 * bench: offscreen frames with a fragment shader that does arithmetic, the
 * load of diting-gpu-bench (the same map, the same defaults: 10 s, 1280 x 720,
 * 1000 turns a pixel), so that Vulkan and OpenGL ES can be compared on one
 * GPU. The GPU's own time a frame comes from timestamp queries. The count of
 * turns is fixed when the shaders are compiled (10, 100, 1000 or 10000), as
 * in diting-gpu-bench, where with the count a uniform the compiler folded the
 * loop away.
 *
 * No window, no compositor: everything is drawn into images and read back.
 * The user has to be allowed the render node (/dev/dri/renderD*: the render
 * group, or the seat of the logged-in user). Root may run it: no FastRPC in
 * here, unlike the NPU tools.
 */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <vulkan/vulkan.h>

#include "shaders.h"

#define TIMEOUT_NS UINT64_C(30000000000)
#define SIDE 256			/* the frame of the checks that draw */
#define TEX 16				/* the texture of the texture check, and its frame */
#define MEBI UINT64_C(1048576)
#define MAX_QUERIES 128			/* timestamp queries a batch of frames uses */
#define RED32 0xff0000ffu		/* four bytes: R, G, B, A = 255, 0, 0, 255 */
#define GREEN32 0xff00ff00u
#define BLUE32 0xffff0000u
#define BLOCK 8
#define BLOCKS 16

static const char help[] = ""
	"Usage: diting-vulkan-test [--gpu N] [check [name...]] | info | bench [seconds] [width] [height] [iterations]\n"
	"\n"
	"Does Vulkan work on this GPU, without a window, and how fast.\n"
	"\n"
	"  (nothing)        the checks, all of them, PASS or FAIL each\n"
	"  check name...    some of them: memory image-copy clear draw texture compute\n"
	"                   timestamps dmabuf\n"
	"  info             the device, queues, memory, formats, extensions, dma-buf\n"
	"  bench            offscreen frames with a fragment shader that does arithmetic\n"
	"    seconds        how long to draw for (10; 0: one frame)\n"
	"    width height   of the frame (1280 x 720)\n"
	"    iterations     turns of the shader's loop for every pixel (1000):\n"
	"                   10, 100, 1000 or 10000; a frame costs width x height x iterations\n"
	"  --gpu N          the device as the loader orders them (0): on this phone 0\n"
	"                   is the Adreno (Turnip) and 1 llvmpipe, the software rasterizer\n"
	"\n"
	"Examples:\n"
	"  diting-vulkan-test\n"
	"      the eight checks on the Adreno\n"
	"  diting-vulkan-test info\n"
	"      what the driver can do, before writing a program against it\n"
	"  diting-vulkan-test bench 20\n"
	"      20 s of the load diting-gpu-bench draws, to compare the two on one GPU\n"
	"      (one after the other: run at once, each disturbs the other's numbers)\n"
	"  diting-vulkan-test --gpu 1\n"
	"      llvmpipe, for a comparison\n"
	"  diting-vulkan-test bench 20 & diting-gpu-metrics 10 1\n"
	"      the load, with the GPU's busy time, clock and temperature beside it\n"
	"\n"
	"The program ends with 0 when every check passed, 1 when one failed, 2 when\n"
	"Vulkan failed. \"Found no drivers!\" means mesa-vulkan-drivers is not installed.\n"
	"With VULKAN_TEST_TRACE in the environment every call is named on stderr as it\n"
	"is made: the last one named is where a run that stops early stopped.\n";

static const char *step = "the start of the program";
static const char *doing = "the start";	/* the check or the bench whose command buffer is waited for */
static VkInstance instance;
static VkPhysicalDevice gpu;
static VkPhysicalDeviceProperties properties;
static VkPhysicalDeviceMemoryProperties memory;
static VkDevice device;
static VkQueue queue;
static uint32_t family;
static VkCommandPool pool;
static VkCommandBuffer cmd;
static VkFence fence;
static VkQueryPool queries;
static int have_timestamps;
static uint64_t timestamp_mask;
static double timestamp_period;
static const char *enabled[3];			/* the device extensions asked for when it is opened */
static uint32_t enabled_count;
static int exportable_dmabuf;		/* the device has the extensions for it */
static uint32_t timestamp_bits;
static VkDescriptorSetLayout texture_set_layout;
static int passed, failed, skipped;
static VkRenderPass pass;		/* clears, and ends ready to copy from */
static VkRenderPass pass_stay;		/* the bench: no clear, the image stays where it is */
static VkPipelineLayout layout_plain, layout_texture, layout_frame;

static void die(const char *what, VkResult result)
{
	fprintf(stderr, "diting-vulkan-test: %s: %s (VkResult %d%s)\n", step, what, (int)result,
		result == VK_ERROR_DEVICE_LOST ? "; the GPU was lost: see the kernel log" : "");
	exit(2);
}

static int trace;			/* VULKAN_TEST_TRACE in the environment: every call named on stderr as it is made */

/* a call whose result is checked; T: one that returns nothing */
#define V(call) do { if (trace) fprintf(stderr, "> %s\n", #call); VkResult r_ = (call); if (r_ != VK_SUCCESS) die(#call, r_); } while (0)
#define T(call) do { if (trace) fprintf(stderr, "> %s\n", #call); call; } while (0)

/* what the next submit belongs to: said if the GPU does not come back */
static void at(const char *what)
{
	step = what;
}

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

/* a pattern that is different in every word, to recognise */
static uint32_t hash32(uint32_t x)
{
	x ^= x >> 16;
	x *= 0x7feb352du;
	x ^= x >> 15;
	x *= 0x846ca68bu;
	x ^= x >> 16;
	return x;
}

static const char *type_name(VkPhysicalDeviceType type)
{
	switch (type) {
	case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU: return "integrated GPU";
	case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU: return "discrete GPU";
	case VK_PHYSICAL_DEVICE_TYPE_CPU: return "software, a CPU rasterizer";
	case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU: return "virtual GPU";
	default: return "another kind of device";
	}
}

static void version(uint32_t v, char *out)
{
	sprintf(out, "%u.%u.%u", VK_VERSION_MAJOR(v), VK_VERSION_MINOR(v), VK_VERSION_PATCH(v));
}

static int memory_type(uint32_t bits, VkMemoryPropertyFlags wanted)
{
	for (uint32_t i = 0; i < memory.memoryTypeCount; i++)
		if ((bits & (1u << i)) && (memory.memoryTypes[i].propertyFlags & wanted) == wanted)
			return (int)i;
	return -1;
}

struct buffer {
	VkBuffer buffer;
	VkDeviceMemory memory;
	VkDeviceSize size;
	void *mapped;
};

struct image {
	VkImage image;
	VkDeviceMemory memory;
	VkImageView view;
	uint32_t width, height;
};

/* a buffer in memory of the first type with these properties (the first
 * available otherwise); mapped when that memory is host-visible */
static void make_buffer(struct buffer *b, VkDeviceSize size, VkBufferUsageFlags usage, VkMemoryPropertyFlags flags, const void *next)
{
	VkBufferCreateInfo create = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .pNext = next, .size = size, .usage = usage,
		.sharingMode = VK_SHARING_MODE_EXCLUSIVE };
	VkMemoryRequirements requirements;
	VkMemoryAllocateInfo allocate;
	int type;

	at("vkCreateBuffer");
	V(vkCreateBuffer(device, &create, NULL, &b->buffer));
	T(vkGetBufferMemoryRequirements(device, b->buffer, &requirements));
	if ((type = memory_type(requirements.memoryTypeBits, flags)) < 0 && (type = memory_type(requirements.memoryTypeBits, 0)) < 0) {
		fprintf(stderr, "diting-vulkan-test: no memory type for a buffer\n");
		exit(2);
	}
	allocate = (VkMemoryAllocateInfo){ .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = requirements.size,
		.memoryTypeIndex = (uint32_t)type };
	at("vkAllocateMemory (a buffer)");
	V(vkAllocateMemory(device, &allocate, NULL, &b->memory));
	V(vkBindBufferMemory(device, b->buffer, b->memory, 0));
	b->size = size;
	b->mapped = NULL;
	if (memory.memoryTypes[type].propertyFlags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)
		V(vkMapMemory(device, b->memory, 0, VK_WHOLE_SIZE, 0, &b->mapped));
}

/* what the CPU wrote is made visible to the GPU, and what the GPU wrote to the CPU: nothing to do on coherent memory, done anyway */
static void flush(struct buffer *b)
{
	VkMappedMemoryRange range = { .sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE, .memory = b->memory, .offset = 0, .size = VK_WHOLE_SIZE };

	V(vkFlushMappedMemoryRanges(device, 1, &range));
}

static void invalidate(struct buffer *b)
{
	VkMappedMemoryRange range = { .sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE, .memory = b->memory, .offset = 0, .size = VK_WHOLE_SIZE };

	V(vkInvalidateMappedMemoryRanges(device, 1, &range));
}

/* an R8G8B8A8 image, tiled, in device memory when there is such a memory */
static void make_image(struct image *im, uint32_t width, uint32_t height, VkImageUsageFlags usage)
{
	VkImageCreateInfo create = { .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .imageType = VK_IMAGE_TYPE_2D,
		.format = VK_FORMAT_R8G8B8A8_UNORM, .extent = { width, height, 1 }, .mipLevels = 1, .arrayLayers = 1,
		.samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = usage,
		.sharingMode = VK_SHARING_MODE_EXCLUSIVE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED };
	VkImageViewCreateInfo view = { .sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .viewType = VK_IMAGE_VIEW_TYPE_2D,
		.format = VK_FORMAT_R8G8B8A8_UNORM, .subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 } };
	VkMemoryRequirements requirements;
	VkMemoryAllocateInfo allocate;
	int type;

	at("vkCreateImage");
	V(vkCreateImage(device, &create, NULL, &im->image));
	T(vkGetImageMemoryRequirements(device, im->image, &requirements));
	if ((type = memory_type(requirements.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) < 0 &&
	    (type = memory_type(requirements.memoryTypeBits, 0)) < 0) {
		fprintf(stderr, "diting-vulkan-test: no memory type for an image\n");
		exit(2);
	}
	allocate = (VkMemoryAllocateInfo){ .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = requirements.size,
		.memoryTypeIndex = (uint32_t)type };
	at("vkAllocateMemory (an image)");
	V(vkAllocateMemory(device, &allocate, NULL, &im->memory));
	V(vkBindImageMemory(device, im->image, im->memory, 0));
	view.image = im->image;
	V(vkCreateImageView(device, &view, NULL, &im->view));
	im->width = width;
	im->height = height;
}

static VkShaderModule shader(const uint32_t *code, size_t size)
{
	VkShaderModuleCreateInfo create = { .sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = size, .pCode = code };
	VkShaderModule module;

	at("vkCreateShaderModule");
	V(vkCreateShaderModule(device, &create, NULL, &module));
	return module;
}

/* One render pass over one R8G8B8A8 attachment: `load` is what is done with what is there at the start; the image is in the colour attachment's layout before it. */
static VkRenderPass make_pass(VkAttachmentLoadOp load, VkImageLayout final_layout)
{
	VkAttachmentDescription attachment = { .format = VK_FORMAT_R8G8B8A8_UNORM, .samples = VK_SAMPLE_COUNT_1_BIT,
		.loadOp = load, .storeOp = VK_ATTACHMENT_STORE_OP_STORE,
		.initialLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, .finalLayout = final_layout };
	VkAttachmentReference reference = { .attachment = 0, .layout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL };
	VkSubpassDescription subpass = { .pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS, .colorAttachmentCount = 1, .pColorAttachments = &reference };
	VkRenderPassCreateInfo create = { .sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO, .attachmentCount = 1, .pAttachments = &attachment,
		.subpassCount = 1, .pSubpasses = &subpass };
	VkRenderPass render_pass;

	at("vkCreateRenderPass");
	V(vkCreateRenderPass(device, &create, NULL, &render_pass));
	return render_pass;
}

static VkFramebuffer make_framebuffer(VkRenderPass render_pass, const struct image *target)
{
	VkFramebufferCreateInfo create = { .sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, .renderPass = render_pass,
		.attachmentCount = 1, .pAttachments = &target->view, .width = target->width, .height = target->height, .layers = 1 };
	VkFramebuffer framebuffer;

	at("vkCreateFramebuffer");
	V(vkCreateFramebuffer(device, &create, NULL, &framebuffer));
	return framebuffer;
}

/* a pipeline layout: the set layout (none: NULL) and push constants of a size for stages */
static VkPipelineLayout make_layout(VkDescriptorSetLayout set_layout, VkShaderStageFlags push_stages, uint32_t push_size)
{
	VkPushConstantRange range = { .stageFlags = push_stages, .offset = 0, .size = push_size };
	VkPipelineLayoutCreateInfo create = { .sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = set_layout ? 1 : 0,
		.pSetLayouts = &set_layout, .pushConstantRangeCount = push_size ? 1 : 0, .pPushConstantRanges = &range };
	VkPipelineLayout layout;

	at("vkCreatePipelineLayout");
	V(vkCreatePipelineLayout(device, &create, NULL, &layout));
	return layout;
}

/* a pipeline that draws triangles: a vertex and a fragment shader, with or without a vertex buffer (x, y of each vertex), for a frame of this size */
static VkPipeline make_pipeline(VkRenderPass render_pass, uint32_t width, uint32_t height, const uint32_t *vs, size_t vs_size,
	const uint32_t *fs, size_t fs_size, int with_vertices, VkPipelineLayout layout)
{
	VkShaderModule vertex = shader(vs, vs_size), fragment = shader(fs, fs_size);
	VkPipelineShaderStageCreateInfo stages[2] = {
		{ .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_VERTEX_BIT, .module = vertex, .pName = "main" },
		{ .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_FRAGMENT_BIT, .module = fragment, .pName = "main" },
	};
	VkVertexInputBindingDescription binding = { .binding = 0, .stride = 2 * sizeof(float), .inputRate = VK_VERTEX_INPUT_RATE_VERTEX };
	VkVertexInputAttributeDescription attribute = { .location = 0, .binding = 0, .format = VK_FORMAT_R32G32_SFLOAT, .offset = 0 };
	VkPipelineVertexInputStateCreateInfo vertex_input = { .sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
		.vertexBindingDescriptionCount = (uint32_t)with_vertices, .pVertexBindingDescriptions = &binding,
		.vertexAttributeDescriptionCount = (uint32_t)with_vertices, .pVertexAttributeDescriptions = &attribute };
	VkPipelineInputAssemblyStateCreateInfo assembly = { .sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
		.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST };
	VkViewport viewport = { .x = 0.0f, .y = 0.0f, .width = (float)width, .height = (float)height, .minDepth = 0.0f, .maxDepth = 1.0f };
	VkRect2D scissor = { .offset = { 0, 0 }, .extent = { width, height } };
	VkPipelineViewportStateCreateInfo viewports = { .sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
		.viewportCount = 1, .pViewports = &viewport, .scissorCount = 1, .pScissors = &scissor };
	VkPipelineRasterizationStateCreateInfo rasterization = { .sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		.polygonMode = VK_POLYGON_MODE_FILL, .cullMode = VK_CULL_MODE_NONE, .frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE, .lineWidth = 1.0f };
	VkPipelineMultisampleStateCreateInfo multisample = { .sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
		.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT };
	VkPipelineColorBlendAttachmentState blend_attachment = { .colorWriteMask = VK_COLOR_COMPONENT_R_BIT | VK_COLOR_COMPONENT_G_BIT |
		VK_COLOR_COMPONENT_B_BIT | VK_COLOR_COMPONENT_A_BIT };
	VkPipelineColorBlendStateCreateInfo blend = { .sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
		.attachmentCount = 1, .pAttachments = &blend_attachment };
	VkGraphicsPipelineCreateInfo create = { .sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, .stageCount = 2, .pStages = stages,
		.pVertexInputState = &vertex_input, .pInputAssemblyState = &assembly, .pViewportState = &viewports,
		.pRasterizationState = &rasterization, .pMultisampleState = &multisample, .pColorBlendState = &blend,
		.layout = layout, .renderPass = render_pass, .subpass = 0 };
	VkPipeline pipeline;

	at("vkCreateGraphicsPipelines");
	V(vkCreateGraphicsPipelines(device, VK_NULL_HANDLE, 1, &create, NULL, &pipeline));
	return pipeline;
}

static VkPipeline make_compute_pipeline(const uint32_t *code, size_t size, VkPipelineLayout layout)
{
	VkPipelineShaderStageCreateInfo stage = { .sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
		.stage = VK_SHADER_STAGE_COMPUTE_BIT, .module = shader(code, size), .pName = "main" };
	VkComputePipelineCreateInfo create = { .sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, .stage = stage, .layout = layout };
	VkPipeline pipeline;

	at("vkCreateComputePipelines");
	V(vkCreateComputePipelines(device, VK_NULL_HANDLE, 1, &create, NULL, &pipeline));
	return pipeline;
}

/* The command buffer: recorded with the functions below, then given to the GPU (one at a time). The GPU has 30 s: a driver that never comes back is reported, not waited for. */
static void begin(void)
{
	VkCommandBufferBeginInfo info = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO, .flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT };

	at("vkBeginCommandBuffer");
	V(vkBeginCommandBuffer(cmd, &info));
}

static void give(void)
{
	VkSubmitInfo submit = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &cmd };
	VkResult result;

	at("vkEndCommandBuffer");
	V(vkEndCommandBuffer(cmd));
	at("vkQueueSubmit");
	V(vkQueueSubmit(queue, 1, &submit, fence));
	result = vkWaitForFences(device, 1, &fence, VK_TRUE, TIMEOUT_NS);
	if (result == VK_TIMEOUT) {
		fprintf(stderr, "diting-vulkan-test: the GPU did not come back in 30 s from %s (a kernel log may say why)\n", doing);
		exit(2);
	}
	if (result != VK_SUCCESS)
		die("vkWaitForFences", result);
	V(vkResetFences(device, 1, &fence));
}

static void begin_render_pass(VkRenderPass render_pass, VkFramebuffer framebuffer, const struct image *target, const float colour[4])
{
	VkClearValue clear = { .color = { { colour[0], colour[1], colour[2], colour[3] } } };
	VkRenderPassBeginInfo info = { .sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, .renderPass = render_pass, .framebuffer = framebuffer,
		.renderArea = { .offset = { 0, 0 }, .extent = { target->width, target->height } }, .clearValueCount = 1, .pClearValues = &clear };

	T(vkCmdBeginRenderPass(cmd, &info, VK_SUBPASS_CONTENTS_INLINE));
}

/* the image from one layout to another; from UNDEFINED its contents are discarded */
static void image_to(VkImage image, VkImageLayout from, VkAccessFlags from_access, VkPipelineStageFlags from_stage,
	VkImageLayout to, VkAccessFlags to_access, VkPipelineStageFlags to_stage)
{
	VkImageMemoryBarrier barrier = { .sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = from_access, .dstAccessMask = to_access,
		.oldLayout = from, .newLayout = to, .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
		.image = image, .subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 } };

	T(vkCmdPipelineBarrier(cmd, from_stage, to_stage, 0, 0, NULL, 0, NULL, 1, &barrier));
}

static void buffer_to(VkBuffer buffer, VkAccessFlags from, VkPipelineStageFlags from_stage, VkAccessFlags to, VkPipelineStageFlags to_stage)
{
	VkBufferMemoryBarrier barrier = { .sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER, .srcAccessMask = from, .dstAccessMask = to,
		.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .buffer = buffer, .offset = 0, .size = VK_WHOLE_SIZE };

	T(vkCmdPipelineBarrier(cmd, from_stage, to_stage, 0, 0, NULL, 1, &barrier, 0, NULL));
}

/* after a transfer wrote a buffer: the next transfer, and the host, may read it */
static void buffer_written(VkBuffer buffer)
{
	buffer_to(buffer, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
		VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_HOST_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT | VK_PIPELINE_STAGE_HOST_BIT);
}

/* the image, in the transfer source layout, into the buffer (whole pixels, row by row) */
static void copy_out(const struct image *im, const struct buffer *out)
{
	VkBufferImageCopy region = { .bufferOffset = 0, .bufferRowLength = im->width, .bufferImageHeight = im->height,
		.imageSubresource = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, .imageOffset = { 0, 0, 0 }, .imageExtent = { im->width, im->height, 1 } };

	T(vkCmdCopyImageToBuffer(cmd, im->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, out->buffer, 1, &region));
	buffer_written(out->buffer);
}

/* the GPU's clock: the query pool has to be reset in a command buffer before it is written (vkCmdResetQueryPool) */
static void stamp(VkPipelineStageFlagBits stage, uint32_t query)
{
	T(vkCmdWriteTimestamp(cmd, stage, queries, query));
}

static void read_stamps(uint64_t *results, uint32_t count)
{
	memset(results, 0, MAX_QUERIES * sizeof *results);
	V(vkGetQueryPoolResults(device, queries, 0, count, MAX_QUERIES * sizeof *results, results, sizeof *results, VK_QUERY_RESULT_64_BIT));
}

/* nanoseconds between two queries, with the bits the GPU's counter has */
static double elapsed(const uint64_t *results, uint32_t query)
{
	return (double)((results[query + 1] - results[query]) & timestamp_mask) * timestamp_period;
}

static void done(const char *name, int ok, const char *format, ...)
{
	va_list ap;

	va_start(ap, format);
	printf("%s %-10s ", ok ? "PASS" : "FAIL", name);
	vprintf(format, ap);
	putchar('\n');
	va_end(ap);
	if (ok)
		passed++;
	else
		failed++;
}

static void skipped_check(const char *name, const char *why)
{
	printf("SKIP %-9s %s\n", name, why);
	skipped++;
}

static int has_extension(const VkExtensionProperties *extensions, uint32_t count, const char *name)
{
	for (uint32_t i = 0; i < count; i++)
		if (!strcmp(extensions[i].extensionName, name))
			return 1;
	return 0;
}

/* the devices as the loader orders them; the one asked for is marked */
static void describe(const VkPhysicalDevice *gpus, uint32_t count, uint32_t index)
{
	VkPhysicalDeviceProperties p;
	char text[32];

	for (uint32_t i = 0; i < count; i++) {
		T(vkGetPhysicalDeviceProperties(gpus[i], &p));
		version(p.apiVersion, text);
		printf("GPU%u: %s (%s), Vulkan %s%s\n", i, p.deviceName, type_name(p.deviceType), text, i == index ? "  <- this one" : "");
	}
}

static VkDescriptorSetLayout make_set_layout(void);

/* The instance, and the device asked for as the loader orders them; printed once. Nothing is made of the driver in this process: a process that is to draw opens the device itself (vulkan_open), so that the GPU's memory is let go of when that process ends. */
static void vulkan_enumerate(uint32_t index)
{
	VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = "diting-vulkan-test", .apiVersion = VK_API_VERSION_1_1 };
	VkInstanceCreateInfo create = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app };
	VkPhysicalDevice *gpus;
	VkQueueFamilyProperties *families;
	VkExtensionProperties *extensions;
	VkPhysicalDeviceDriverProperties driver = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES };
	VkPhysicalDeviceProperties2 properties2 = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &driver };
	VkResult result;
	uint32_t count = 0, valid_bits;

	at("vkCreateInstance");
	if ((result = vkCreateInstance(&create, NULL, &instance)) != VK_SUCCESS) {
		if (result == VK_ERROR_INCOMPATIBLE_DRIVER)
			die("no Vulkan driver is installed: the package is mesa-vulkan-drivers (vulkaninfo says \"Found no drivers!\" without it)", result);
		die("vkCreateInstance", result);
	}
	at("vkEnumeratePhysicalDevices");
	V(vkEnumeratePhysicalDevices(instance, &count, NULL));
	if (!count)
		die("no Vulkan device: is a driver installed? (mesa-vulkan-drivers)", VK_ERROR_INCOMPATIBLE_DRIVER);
	gpus = calloc(count, sizeof *gpus);
	V(vkEnumeratePhysicalDevices(instance, &count, gpus));
	describe(gpus, count, index);
	if (index >= count) {
		fprintf(stderr, "diting-vulkan-test: there is no GPU%u\n", index);
		exit(2);
	}
	gpu = gpus[index];
	vkGetPhysicalDeviceProperties(gpu, &properties);
	vkGetPhysicalDeviceMemoryProperties(gpu, &memory);
	vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, NULL);
	families = calloc(count, sizeof *families);
	vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, families);
	family = UINT32_MAX;
	for (uint32_t i = 0; i < count; i++) {
		if ((families[i].queueFlags & (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT)) == (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT)) {
			family = i;
			break;
		}
	}
	if (family == UINT32_MAX) {
		fprintf(stderr, "diting-vulkan-test: %s has no queue that draws and that computes\n", properties.deviceName);
		exit(2);
	}
	valid_bits = families[family].timestampValidBits;
	free(families);
	have_timestamps = properties.limits.timestampComputeAndGraphics && valid_bits > 0 && properties.limits.timestampPeriod > 0.0f;
	timestamp_bits = valid_bits;
	timestamp_mask = valid_bits >= 64 ? ~UINT64_C(0) : (UINT64_C(1) << valid_bits) - 1;
	timestamp_period = properties.limits.timestampPeriod;

	/* what the device has of the extensions that matter here, and so what is asked of it when it is opened */
	vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, NULL);
	extensions = calloc(count ? count : 1, sizeof *extensions);
	vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, extensions);
	exportable_dmabuf = has_extension(extensions, count, "VK_KHR_external_memory_fd") && has_extension(extensions, count, "VK_EXT_external_memory_dma_buf");
	if (exportable_dmabuf) {
		enabled[enabled_count++] = "VK_KHR_external_memory_fd";
		enabled[enabled_count++] = "VK_EXT_external_memory_dma_buf";
	}
	if (has_extension(extensions, count, "VK_KHR_driver_properties")) {
		enabled[enabled_count++] = "VK_KHR_driver_properties";
		vkGetPhysicalDeviceProperties2(gpu, &properties2);
		printf("    %s, %s\n", driver.driverName, driver.driverInfo);
	}
	free(extensions);
}

/* the device of the enumerated GPU, with what every check and the bench need with it: in the process that is to use it */
static void vulkan_open(void)
{
	float priority = 1.0f;
	VkDeviceQueueCreateInfo queue_create = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueFamilyIndex = family,
		.queueCount = 1, .pQueuePriorities = &priority };
	VkDeviceCreateInfo device_create = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue_create,
		.enabledExtensionCount = enabled_count, .ppEnabledExtensionNames = enabled };
	VkCommandPoolCreateInfo pool_create = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .queueFamilyIndex = family };
	VkCommandBufferAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
		.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1 };
	VkFenceCreateInfo fence_create = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
	VkQueryPoolCreateInfo query_create = { .sType = VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO, .queryType = VK_QUERY_TYPE_TIMESTAMP, .queryCount = MAX_QUERIES };

	at("vkCreateDevice");
	V(vkCreateDevice(gpu, &device_create, NULL, &device));
	vkGetDeviceQueue(device, family, 0, &queue);
	V(vkCreateCommandPool(device, &pool_create, NULL, &pool));
	allocate.commandPool = pool;
	V(vkAllocateCommandBuffers(device, &allocate, &cmd));
	V(vkCreateFence(device, &fence_create, NULL, &fence));
	if (have_timestamps)
		V(vkCreateQueryPool(device, &query_create, NULL, &queries));
	pass = make_pass(VK_ATTACHMENT_LOAD_OP_CLEAR, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL);
	pass_stay = make_pass(VK_ATTACHMENT_LOAD_OP_DONT_CARE, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL);
	layout_plain = make_layout(NULL, 0, 0);
	texture_set_layout = make_set_layout();
	layout_texture = make_layout(texture_set_layout, VK_SHADER_STAGE_FRAGMENT_BIT, 2 * sizeof(float));
	layout_frame = make_layout(NULL, VK_SHADER_STAGE_FRAGMENT_BIT, sizeof(float));
}

/* the set layout of the texture check: one combined image sampler, read by the fragment shader */
static VkDescriptorSetLayout make_set_layout(void)
{
	VkDescriptorSetLayoutBinding binding = { .binding = 0, .descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
		.descriptorCount = 1, .stageFlags = VK_SHADER_STAGE_FRAGMENT_BIT };
	VkDescriptorSetLayoutCreateInfo create = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 1, .pBindings = &binding };
	VkDescriptorSetLayout layout;

	at("vkCreateDescriptorSetLayout");
	V(vkCreateDescriptorSetLayout(device, &create, NULL, &layout));
	return layout;
}

/* the corners of the triangle of the draw checks, in clip space: it covers the half of the frame above the diagonal */
static const float corners[3][2] = { { -1.0f, -1.0f }, { 1.0f, -1.0f }, { -1.0f, 1.0f } };

static void check_memory(void)
{
	struct buffer a, b, c;
	const VkDeviceSize size = 32 * MEBI;
	VkBufferCopy copy = { .srcOffset = 0, .dstOffset = 0, .size = size };
	uint64_t stamps[MAX_QUERIES];
	char rate[48] = "";
	int wrong = 0;

	doing = "memory";
	make_buffer(&a, size, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	make_buffer(&b, size, VK_BUFFER_USAGE_TRANSFER_SRC_BIT | VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT, NULL);
	make_buffer(&c, size, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	for (VkDeviceSize i = 0; i < size / 4; i++)
		((uint32_t *)a.mapped)[i] = hash32((uint32_t)i);
	flush(&a);
	begin();
	if (have_timestamps) {
		T(vkCmdResetQueryPool(cmd, queries, 0, MAX_QUERIES));
		stamp(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0);
	}
	T(vkCmdCopyBuffer(cmd, a.buffer, b.buffer, 1, &copy));
	buffer_written(b.buffer);
	T(vkCmdCopyBuffer(cmd, b.buffer, c.buffer, 1, &copy));
	buffer_written(c.buffer);
	if (have_timestamps) {
		buffer_to(c.buffer, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT);
		stamp(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 1);
	}
	give();
	if (have_timestamps) {
		read_stamps(stamps, 2);
		snprintf(rate, sizeof rate, ", %.1f GB/s", (double)(2 * size) / elapsed(stamps, 0));
	}
	invalidate(&c);
	for (VkDeviceSize i = 0; i < size / 4; i++)
		wrong += ((uint32_t *)c.mapped)[i] != ((uint32_t *)a.mapped)[i];
	done("memory", wrong == 0, "32 MiB written by the CPU, copied by the GPU (A -> B -> C), read back: %d wrong of %lu%s",
		wrong, (unsigned long)(size / 4), rate);
}

static void check_image_copy(void)
{
	struct buffer in, out;
	struct image im;
	VkBufferImageCopy region = { .bufferOffset = 0, .bufferRowLength = SIDE, .bufferImageHeight = SIDE,
		.imageSubresource = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, .imageOffset = { 0, 0, 0 }, .imageExtent = { SIDE, SIDE, 1 } };
	int wrong = 0;

	doing = "image-copy";
	make_buffer(&in, SIDE * SIDE * 4, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	make_buffer(&out, SIDE * SIDE * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	make_image(&im, SIDE, SIDE, VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
	for (int i = 0; i < SIDE * SIDE; i++)
		((uint32_t *)in.mapped)[i] = hash32((uint32_t)i ^ 0x55aa55aau);
	flush(&in);
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	T(vkCmdCopyBufferToImage(cmd, in.buffer, im.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region));
	image_to(im.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	copy_out(&im, &out);
	give();
	invalidate(&out);
	for (int i = 0; i < SIDE * SIDE; i++)
		wrong += ((uint32_t *)out.mapped)[i] != ((uint32_t *)in.mapped)[i];
	done("image-copy", wrong == 0, "a buffer into a tiled %d x %d image and back: %d wrong of %d pixels", SIDE, SIDE, wrong, SIDE * SIDE);
}

static void check_clear(void)
{
	struct image im;
	struct buffer out;
	VkFramebuffer framebuffer;
	int wrong = 0;

	doing = "clear";
	make_image(&im, SIDE, SIDE, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
	make_buffer(&out, SIDE * SIDE * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	framebuffer = make_framebuffer(pass, &im);
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
	begin_render_pass(pass, framebuffer, &im, (const float[4]){ 0.0f, 1.0f, 0.0f, 1.0f });
	T(vkCmdEndRenderPass(cmd));
	image_to(im.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	copy_out(&im, &out);
	give();
	invalidate(&out);
	for (int i = 0; i < SIDE * SIDE; i++)
		wrong += ((uint32_t *)out.mapped)[i] != GREEN32;
	done("clear", wrong == 0, "an image cleared to green by a render pass, read back: %d wrong of %d pixels", wrong, SIDE * SIDE);
}

/* the triangle drawn into the image; the image has to be ready to be drawn into */
static void draw_triangle(VkPipeline pipeline, const struct buffer *vertices)
{
	VkDeviceSize zero = 0;

	T(vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline));
	T(vkCmdBindVertexBuffers(cmd, 0, 1, &vertices->buffer, &zero));
	T(vkCmdDraw(cmd, 3, 1, 0, 0));
}

static void check_draw(void)
{
	struct image im;
	struct buffer out, vertices;
	VkFramebuffer framebuffer;
	VkPipeline pipeline;
	const uint32_t *p;
	int red = 0, other = 0, spots;

	doing = "draw";
	make_image(&im, SIDE, SIDE, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
	make_buffer(&out, SIDE * SIDE * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	make_buffer(&vertices, sizeof corners, VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	memcpy(vertices.mapped, corners, sizeof corners);
	flush(&vertices);
	framebuffer = make_framebuffer(pass, &im);
	pipeline = make_pipeline(pass, SIDE, SIDE, triangle_vert, sizeof triangle_vert, solid_frag, sizeof solid_frag, 1, layout_plain);
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
	begin_render_pass(pass, framebuffer, &im, (const float[4]){ 0.0f, 0.0f, 1.0f, 1.0f });
	draw_triangle(pipeline, &vertices);
	T(vkCmdEndRenderPass(cmd));
	image_to(im.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	copy_out(&im, &out);
	give();
	invalidate(&out);
	p = out.mapped;
	for (int i = 0; i < SIDE * SIDE; i++) {
		if (p[i] == RED32)
			red++;
		else if (p[i] != BLUE32)
			other++;
	}
	spots = p[SIDE / 3 * SIDE + SIDE / 3] == RED32 && p[(SIDE - 6) * SIDE + SIDE - 6] == BLUE32 &&
		p[(SIDE - 6) * SIDE + 5] == BLUE32 && p[5 * SIDE + SIDE - 6] == BLUE32;
	done("draw", other == 0 && abs(red - SIDE * SIDE / 2) <= SIDE * SIDE / 200 && spots,
		"a red triangle over half of a blue %d x %d frame: %d red pixels (about %d), %d of neither colour, %s",
		SIDE, SIDE, red, SIDE * SIDE / 2, other, spots ? "centre and corners right" : "centre or a corner wrong");
}

static void check_texture(void)
{
	struct image texture, im;
	struct buffer upload, out;
	VkFramebuffer framebuffer;
	VkPipeline pipeline;
	VkSampler sampler;
	VkDescriptorPool descriptor_pool;
	VkDescriptorSet set;
	VkDescriptorPoolSize pool_size = { .type = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = 1 };
	VkDescriptorPoolCreateInfo pool_create = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 1, .pPoolSizes = &pool_size };
	VkDescriptorSetAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorSetCount = 1, .pSetLayouts = &texture_set_layout };
	VkDescriptorImageInfo image_info;
	VkWriteDescriptorSet write;
	VkSamplerCreateInfo sampler_create = { .sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, .magFilter = VK_FILTER_NEAREST, .minFilter = VK_FILTER_NEAREST,
		.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST, .addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
		.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE, .addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
		.borderColor = VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK };
	VkBufferImageCopy region = { .bufferOffset = 0, .bufferRowLength = TEX, .bufferImageHeight = TEX,
		.imageSubresource = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, .imageOffset = { 0, 0, 0 }, .imageExtent = { TEX, TEX, 1 } };
	float size[2] = { (float)TEX, (float)TEX };
	int wrong = 0;

	doing = "texture";
	make_image(&texture, TEX, TEX, VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT);
	make_image(&im, TEX, TEX, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
	make_buffer(&upload, TEX * TEX * 4, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	make_buffer(&out, TEX * TEX * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	for (int i = 0; i < TEX * TEX; i++)
		((uint32_t *)upload.mapped)[i] = hash32((uint32_t)i + 1u);
	flush(&upload);
	framebuffer = make_framebuffer(pass, &im);
	pipeline = make_pipeline(pass, TEX, TEX, fullscreen_vert, sizeof fullscreen_vert, texture_frag, sizeof texture_frag, 0, layout_texture);
	at("vkCreateSampler");
	V(vkCreateSampler(device, &sampler_create, NULL, &sampler));
	at("vkCreateDescriptorPool");
	V(vkCreateDescriptorPool(device, &pool_create, NULL, &descriptor_pool));
	allocate.descriptorPool = descriptor_pool;
	V(vkAllocateDescriptorSets(device, &allocate, &set));
	image_info = (VkDescriptorImageInfo){ .sampler = sampler, .imageView = texture.view, .imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
	write = (VkWriteDescriptorSet){ .sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .dstBinding = 0, .descriptorCount = 1,
		.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .pImageInfo = &image_info };
	T(vkUpdateDescriptorSets(device, 1, &write, 0, NULL));
	begin();
	image_to(texture.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	T(vkCmdCopyBufferToImage(cmd, upload.buffer, texture.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region));
	image_to(texture.image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_ACCESS_TRANSFER_WRITE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
		VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_SHADER_READ_BIT, VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
	begin_render_pass(pass, framebuffer, &im, (const float[4]){ 0.0f, 0.0f, 1.0f, 1.0f });
	T(vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline));
	T(vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, layout_texture, 0, 1, &set, 0, NULL));
	T(vkCmdPushConstants(cmd, layout_texture, VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof size, size));
	T(vkCmdDraw(cmd, 3, 1, 0, 0));
	T(vkCmdEndRenderPass(cmd));
	image_to(im.image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	copy_out(&im, &out);
	give();
	invalidate(&out);
	for (int i = 0; i < TEX * TEX; i++)
		wrong += ((uint32_t *)out.mapped)[i] != ((uint32_t *)upload.mapped)[i];
	done("texture", wrong == 0, "a %d x %d texture drawn through a nearest sampler, read back: %d wrong of %d pixels", TEX, TEX, wrong, TEX * TEX);
}

static void check_compute(void)
{
	enum { GRID = 128, GROUP = 8 };	/* GRID x GRID invocations in groups of GROUP x GROUP */
	VkDescriptorSetLayoutBinding binding = { .binding = 0, .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
		.descriptorCount = 1, .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT };
	VkDescriptorSetLayoutCreateInfo layout_create = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 1, .pBindings = &binding };
	VkDescriptorPoolSize pool_size = { .type = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1 };
	VkDescriptorPoolCreateInfo pool_create = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 1, .pPoolSizes = &pool_size };
	VkDescriptorBufferInfo buffer_info;
	VkWriteDescriptorSet write;
	VkDescriptorSetLayout set_layout;
	VkPipelineLayout layout;
	VkDescriptorPool descriptor_pool;
	VkDescriptorSet set;
	VkPipeline pipeline;
	struct buffer out;
	uint32_t width = GRID;
	int wrong = 0;

	doing = "compute";
	make_buffer(&out, GRID * GRID * 4, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	/* the buffer is bound to the shader through a descriptor: set 0, binding 0, as the shader names it */
	at("vkCreateDescriptorSetLayout (compute)");
	V(vkCreateDescriptorSetLayout(device, &layout_create, NULL, &set_layout));
	layout = make_layout(set_layout, VK_SHADER_STAGE_COMPUTE_BIT, sizeof width);
	pipeline = make_compute_pipeline(fill_comp, sizeof fill_comp, layout);
	at("vkCreateDescriptorPool (compute)");
	V(vkCreateDescriptorPool(device, &pool_create, NULL, &descriptor_pool));
	VkDescriptorSetAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = descriptor_pool,
		.descriptorSetCount = 1, .pSetLayouts = &set_layout };
	V(vkAllocateDescriptorSets(device, &allocate, &set));
	buffer_info = (VkDescriptorBufferInfo){ .buffer = out.buffer, .offset = 0, .range = out.size };
	write = (VkWriteDescriptorSet){ .sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .dstBinding = 0, .descriptorCount = 1,
		.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &buffer_info };
	vkUpdateDescriptorSets(device, 1, &write, 0, NULL);
	begin();
	vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
	vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, layout, 0, 1, &set, 0, NULL);
	vkCmdPushConstants(cmd, layout, VK_SHADER_STAGE_COMPUTE_BIT, 0, sizeof width, &width);
	vkCmdDispatch(cmd, GRID / GROUP, GRID / GROUP, 1);
	buffer_to(out.buffer, VK_ACCESS_SHADER_WRITE_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_ACCESS_HOST_READ_BIT, VK_PIPELINE_STAGE_HOST_BIT);
	give();
	invalidate(&out);
	for (int i = 0; i < GRID * GRID; i++)
		wrong += ((uint32_t *)out.mapped)[i] != (uint32_t)i * 3u + 7u;
	done("compute", wrong == 0, "%d invocations of a compute shader writing a storage buffer it is bound to, read back: %d wrong of %d",
		GRID * GRID, wrong, GRID * GRID);
}

/* after what was drawn: nothing more is written when the next query is taken */
static void wait_drawn(void)
{
	VkMemoryBarrier barrier = { .sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, .dstAccessMask = 0 };

	T(vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 0, 1, &barrier, 0, NULL, 0, NULL));
}

static void check_timestamps(void)
{
	struct image im;
	struct buffer vertices;
	VkFramebuffer framebuffer;
	VkPipeline pipeline;
	uint64_t stamps[MAX_QUERIES];
	double wall0, wall1, ns;

	if (!have_timestamps) {
		skipped_check("timestamps", "this device has no timestamp queries");
		return;
	}
	doing = "timestamps";
	make_image(&im, SIDE, SIDE, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
	make_buffer(&vertices, sizeof corners, VK_BUFFER_USAGE_VERTEX_BUFFER_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	memcpy(vertices.mapped, corners, sizeof corners);
	flush(&vertices);
	framebuffer = make_framebuffer(pass_stay, &im);
	pipeline = make_pipeline(pass_stay, SIDE, SIDE, triangle_vert, sizeof triangle_vert, solid_frag, sizeof solid_frag, 1, layout_plain);
	wall0 = now();
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
	T(vkCmdResetQueryPool(cmd, queries, 0, MAX_QUERIES));
	stamp(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0);
	begin_render_pass(pass_stay, framebuffer, &im, (const float[4]){ 0.0f, 0.0f, 1.0f, 1.0f });
	draw_triangle(pipeline, &vertices);
	T(vkCmdEndRenderPass(cmd));
	wait_drawn();
	stamp(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 1);
	give();
	wall1 = now();
	read_stamps(stamps, 2);
	ns = elapsed(stamps, 0);
	done("timestamps", stamps[1] > stamps[0] && ns > 0 && ns <= (wall1 - wall0) * 1e9,
		"a triangle drawn between two reads of the GPU's clock: %.1f us on the GPU, %.2f ms from outside (%u bits, %.1f ns a tick)",
		ns / 1e3, (wall1 - wall0) * 1e3, timestamp_bits, timestamp_period);
}

static void check_dmabuf(void)
{
	VkExternalMemoryBufferCreateInfo external = { .sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_BUFFER_CREATE_INFO,
		.handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT };
	VkBufferCreateInfo create = { .sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .pNext = &external, .size = MEBI, .usage = VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
		.sharingMode = VK_SHARING_MODE_EXCLUSIVE };
	VkExportMemoryAllocateInfo export = { .sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT };
	VkMemoryDedicatedAllocateInfo dedicated = { .sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO };
	VkMemoryAllocateInfo allocate = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .pNext = &export };
	VkMemoryRequirements requirements;
	VkMemoryGetFdInfoKHR info = { .sType = VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR, .handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT };
	PFN_vkGetMemoryFdKHR get_fd = (PFN_vkGetMemoryFdKHR)vkGetDeviceProcAddr(device, "vkGetMemoryFdKHR");
	VkDeviceMemory memory;
	VkBuffer buffer;
	off_t size;
	int fd, type;

	if (!exportable_dmabuf) {
		skipped_check("dmabuf", "the driver has no VK_EXT_external_memory_dma_buf and VK_KHR_external_memory_fd");
		return;
	}
	doing = "dmabuf";
	at("vkCreateBuffer (to be exported)");
	V(vkCreateBuffer(device, &create, NULL, &buffer));
	T(vkGetBufferMemoryRequirements(device, buffer, &requirements));
	if ((type = memory_type(requirements.memoryTypeBits, 0)) < 0) {
		fprintf(stderr, "diting-vulkan-test: no memory type for a buffer\n");
		exit(2);
	}
	allocate.allocationSize = requirements.size;
	allocate.memoryTypeIndex = (uint32_t)type;
	export.pNext = &dedicated;
	dedicated.buffer = buffer;
	at("vkAllocateMemory (exportable as a dma-buf)");
	V(vkAllocateMemory(device, &allocate, NULL, &memory));
	V(vkBindBufferMemory(device, buffer, memory, 0));
	info.memory = memory;
	if (!get_fd)
		die("vkGetMemoryFdKHR is not to be had", VK_ERROR_EXTENSION_NOT_PRESENT);
	at("vkGetMemoryFdKHR (a dma-buf)");
	V(get_fd(device, &info, &fd));
	size = fd >= 0 ? lseek(fd, 0, SEEK_END) : -1;
	if (fd >= 0)
		close(fd);
	done("dmabuf", fd >= 0 && (uint64_t)size == requirements.size, "device memory of a buffer handed out as a dma-buf: %s",
		fd < 0 ? "no descriptor" : size >= 0 ? "a descriptor, the right size" : "a descriptor whose size cannot be read");
}

/* A check, or the bench, in a child of its own, which opens the device itself: when it ends, the GPU's memory is let go of. The child says by how it ends: 0 passed, 1 failed, 3 skipped (2: Vulkan failed, said on stderr); killed by a signal, the driver or the loader crashed in it, and the others still run. Without a child to be had (fork fails), it runs here. */
static void run_isolated(const char *name, void (*run)(void))
{
	int saved[3] = { passed, failed, skipped };
	pid_t pid;
	int status;

	passed = failed = skipped = 0;
	fflush(stdout);			/* what this process has printed is not to be printed again by the child */
	pid = fork();
	if (pid == 0) {
		vulkan_open();
		run();
		fflush(stdout);
		_exit(skipped ? 3 : failed ? 1 : 0);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid) {
		vulkan_open();
		run();
		passed += saved[0];
		failed += saved[1];
		skipped += saved[2];
		return;
	}
	passed = saved[0];
	failed = saved[1];
	skipped = saved[2];
	if (WIFSIGNALED(status)) {
		printf("FAIL %-10s the process was killed by signal %d (%s): the driver or the loader crashed in this %s\n",
			name, WTERMSIG(status), strsignal(WTERMSIG(status)), strcmp(name, "bench") ? "check" : "it");
		failed++;
	} else if (WEXITSTATUS(status) == 3) {
		skipped++;
	} else if (WEXITSTATUS(status) != 0) {
		failed++;
	} else {
		passed++;
	}
}

static const struct {
	const char *name;
	void (*run)(void);
} checks[] = {
	{ "memory", check_memory },
	{ "image-copy", check_image_copy },
	{ "clear", check_clear },
	{ "draw", check_draw },
	{ "texture", check_texture },
	{ "compute", check_compute },
	{ "timestamps", check_timestamps },
	{ "dmabuf", check_dmabuf },
};

static const int loop_counts[] = { 10, 100, 1000, 10000 };
static const uint32_t *loop_shaders[] = { loop10_frag, loop100_frag, loop1000_frag, loop10000_frag };
static const size_t loop_sizes[] = { sizeof loop10_frag, sizeof loop100_frag, sizeof loop1000_frag, sizeof loop10000_frag };
/* sixteen places in the frame, each an 8 x 8 block of it for the checksum */
static const int places[BLOCKS][2] = {
	{ 3, 5 }, { 77, 31 }, { 200, 5 }, { 311, 97 }, { 5, 233 }, { 150, 177 }, { 401, 289 }, { 611, 3 },
	{ 9, 401 }, { 233, 355 }, { 503, 433 }, { 800, 111 }, { 1, 601 }, { 333, 517 }, { 677, 701 }, { 1, 1 },
};

/* one frame of the bench: the whole frame as one triangle; the frame number moves the map's starting point, so that no two frames are the same */
static void draw_frame(VkPipeline pipeline, VkFramebuffer framebuffer, const struct image *im, long frame)
{
	float f = (float)(frame % 100000);

	begin_render_pass(pass_stay, framebuffer, im, (const float[4]){ 0.0f, 0.0f, 0.0f, 1.0f });
	T(vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline));
	T(vkCmdPushConstants(cmd, layout_frame, VK_SHADER_STAGE_FRAGMENT_BIT, 0, sizeof f, &f));
	T(vkCmdDraw(cmd, 3, 1, 0, 0));
	T(vkCmdEndRenderPass(cmd));
	wait_drawn();
}

static void bench(double seconds, uint32_t width, uint32_t height, int iterations)
{
	struct image im;
	struct buffer out;
	VkFramebuffer framebuffer;
	VkPipeline pipeline;
	uint64_t stamps[MAX_QUERIES];
	const unsigned char *q;
	long frames, frames_then = 0, frame = 0;
	double gpu_ns = 0, gpu_ns_then = 0, t0, t1;
	int batch = MAX_QUERIES / 2, k, n;
	uint32_t hash = 2166136261u;

	for (k = 0; k < 4 && loop_counts[k] != iterations; k++)
		;
	doing = "bench";
	make_image(&im, width, height, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT);
	make_buffer(&out, (VkDeviceSize)width * height * 4, VK_BUFFER_USAGE_TRANSFER_DST_BIT, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT, NULL);
	framebuffer = make_framebuffer(pass_stay, &im);
	pipeline = make_pipeline(pass_stay, width, height, fullscreen_vert, sizeof fullscreen_vert, loop_shaders[k], loop_sizes[k], 0, layout_frame);

	/* the first frame on its own: its time on the GPU says how many frames go into a batch */
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_UNDEFINED, 0, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
		VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
	if (have_timestamps) {
		T(vkCmdResetQueryPool(cmd, queries, 0, MAX_QUERIES));
		stamp(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, 0);
	}
	draw_frame(pipeline, framebuffer, &im, frame++);
	if (have_timestamps)
		stamp(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, 1);
	give();
	frames = 1;
	if (have_timestamps) {
		read_stamps(stamps, 2);
		gpu_ns = elapsed(stamps, 0);
		batch = (int)(0.25e9 / (gpu_ns > 0 ? gpu_ns : 1.0));
		if (batch < 1) batch = 1;
		if (batch > MAX_QUERIES / 2) batch = MAX_QUERIES / 2;
	}
	printf("    %u x %u, %d turns a pixel, in batches of %d frames\n", width, height, iterations, batch);

	t0 = t1 = now();
	while (seconds > 0 && now() - t0 < seconds) {
		begin();
		if (have_timestamps)
			T(vkCmdResetQueryPool(cmd, queries, 0, MAX_QUERIES));
		for (n = 0; n < batch; n++) {
			if (have_timestamps)
				stamp(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, (uint32_t)(2 * n));
			draw_frame(pipeline, framebuffer, &im, frame++);
			if (have_timestamps)
				stamp(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, (uint32_t)(2 * n + 1));
		}
		give();
		if (have_timestamps) {
			read_stamps(stamps, (uint32_t)(2 * batch));
			for (n = 0; n < batch; n++)
				gpu_ns += elapsed(stamps, (uint32_t)(2 * n));
		}
		frames += batch;
		if (now() - t1 >= 1.0) {
			double t = now();

			if (have_timestamps)
				printf("%4.0fs: %5.1f frames/s (%ld frames), GPU %6.2f ms a frame\n", t - t0, (frames - frames_then) / (t - t1), frames - frames_then,
					(gpu_ns - gpu_ns_then) / 1e6 / (frames - frames_then));
			else
				printf("%4.0fs: %5.1f frames/s (%ld frames)\n", t - t0, (frames - frames_then) / (t - t1), frames - frames_then);
			fflush(stdout);
			frames_then = frames;
			gpu_ns_then = gpu_ns;
			t1 = t;
		}
	}

	/* the last frame, read back: sixteen small blocks of it, hashed, so that a run that drew nothing is seen */
	begin();
	image_to(im.image, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
		VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, VK_ACCESS_TRANSFER_READ_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT);
	copy_out(&im, &out);
	give();
	invalidate(&out);
	q = out.mapped;
	for (int i = 0; i < BLOCKS; i++) {
		int x = places[i][0] * (int)(width - BLOCK) / 1024, y = places[i][1] * (int)(height - BLOCK) / 1024;

		for (int r = 0; r < BLOCK; r++)
			for (int c = 0; c < BLOCK * 4; c++) {
				hash ^= q[((size_t)(y + r) * width + x) * 4 + (size_t)c];
				hash *= 16777619u;
			}
	}
	if (seconds <= 0) {
		if (have_timestamps)
			printf("one frame: GPU %.2f ms, checksum %08x\n", gpu_ns / 1e6, hash);
		else
			printf("one frame: checksum %08x (no time of the GPU's own on this device)\n", hash);
	} else if (have_timestamps)
		printf("%ld frames in %.1f s, the GPU busy %.1f s (%.0f%%), %.2f ms a frame, checksum %08x\n", frames, now() - t0,
			gpu_ns / 1e9, gpu_ns / 1e9 / (now() - t0) * 100, gpu_ns / 1e6 / frames, hash);
	else
		printf("%ld frames in %.1f s, checksum %08x (no time of the GPU's own on this device)\n", frames, now() - t0, hash);
}

/* what formats can be: for each, the uses Vulkan allows it on this device */
static void show_formats(void)
{
	static const struct { VkFormat format; const char *name; } formats[] = {
		{ VK_FORMAT_R8G8B8A8_UNORM, "R8G8B8A8_UNORM" }, { VK_FORMAT_R8G8B8A8_SRGB, "R8G8B8A8_SRGB" },
		{ VK_FORMAT_B8G8R8A8_UNORM, "B8G8R8A8_UNORM" }, { VK_FORMAT_A8B8G8R8_UNORM_PACK32, "A8B8G8R8_UNORM_PACK32" },
		{ VK_FORMAT_R5G6B5_UNORM_PACK16, "R5G6B5_UNORM_PACK16" }, { VK_FORMAT_A2B10G10R10_UNORM_PACK32, "A2B10G10R10_UNORM_PACK32" },
		{ VK_FORMAT_B10G11R11_UFLOAT_PACK32, "B10G11R11_UFLOAT_PACK32" }, { VK_FORMAT_R16G16B16A16_SFLOAT, "R16G16B16A16_SFLOAT" },
		{ VK_FORMAT_R8_UNORM, "R8_UNORM" }, { VK_FORMAT_R16_UNORM, "R16_UNORM" }, { VK_FORMAT_R32_SFLOAT, "R32_SFLOAT" },
		{ VK_FORMAT_R32G32_SFLOAT, "R32G32_SFLOAT" },
		{ VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, "G8_B8R8_2PLANE_420_UNORM (NV12)" }, { VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM, "G8_B8_R8_3PLANE_420_UNORM (I420)" },
		{ VK_FORMAT_G16_B16R16_2PLANE_420_UNORM, "G16_B16R16_2PLANE_420_UNORM (P010)" },
		{ VK_FORMAT_D32_SFLOAT, "D32_SFLOAT" }, { VK_FORMAT_X8_D24_UNORM_PACK32, "X8_D24_UNORM_PACK32" }, { VK_FORMAT_S8_UINT, "S8_UINT" },
		{ VK_FORMAT_BC1_RGB_UNORM_BLOCK, "BC1_RGB_UNORM_BLOCK" }, { VK_FORMAT_ETC2_R8G8B8_UNORM_BLOCK, "ETC2_R8G8B8_UNORM_BLOCK" },
		{ VK_FORMAT_ASTC_4x4_UNORM_BLOCK, "ASTC_4x4_UNORM_BLOCK" },
	};
	VkFormatProperties p;
	char uses[160];

	puts("Formats (what each can be used for):");
	for (size_t i = 0; i < sizeof formats / sizeof formats[0]; i++) {
		uses[0] = '\0';
		T(vkGetPhysicalDeviceFormatProperties(gpu, formats[i].format, &p));
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT) strcat(uses, " sampled");
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT) strcat(uses, " filter-linear");
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BIT) strcat(uses, " colour-attachment");
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_COLOR_ATTACHMENT_BLEND_BIT) strcat(uses, " blend");
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT) strcat(uses, " storage");
		if (p.optimalTilingFeatures & VK_FORMAT_FEATURE_STORAGE_IMAGE_ATOMIC_BIT) strcat(uses, " storage-atomic");
		if (p.linearTilingFeatures & VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT) strcat(uses, " sampled-when-linear");
		printf("  %-42s%s\n", formats[i].name, uses[0] ? uses : " nothing");
	}
}

/* the extensions that matter on a phone, and whether an image can be shared as a dma-buf */
static void show_extensions(void)
{
	static const char *const wanted[] = {
		"VK_KHR_swapchain", "VK_KHR_external_memory_fd", "VK_EXT_external_memory_dma_buf", "VK_EXT_external_memory_host",
		"VK_KHR_external_semaphore_fd", "VK_KHR_external_fence_fd", "VK_EXT_image_drm_format_modifier", "VK_KHR_sampler_ycbcr_conversion",
		"VK_KHR_timeline_semaphore", "VK_KHR_push_descriptor", "VK_EXT_descriptor_indexing", "VK_KHR_dynamic_rendering",
		"VK_EXT_custom_border_color", "VK_KHR_maintenance4", "VK_EXT_queue_family_foreign", "VK_KHR_driver_properties",
	};
	VkExtensionProperties *extensions;
	uint32_t count = 0;

	T(vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, NULL));
	extensions = calloc(count ? count : 1, sizeof *extensions);
	T(vkEnumerateDeviceExtensionProperties(gpu, NULL, &count, extensions));
	printf("Extensions: %d. Those that matter on a phone:\n", count);
	for (size_t i = 0; i < sizeof wanted / sizeof wanted[0]; i++)
		printf("  %-36s %s\n", wanted[i], has_extension(extensions, count, wanted[i]) ? "yes" : "no");
	free(extensions);
}

static void show_dma_buf_images(void)
{
	VkPhysicalDeviceExternalImageFormatInfo external = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO,
		.handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT };
	VkPhysicalDeviceImageFormatInfo2 format = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2, .pNext = &external,
		.format = VK_FORMAT_R8G8B8A8_UNORM, .type = VK_IMAGE_TYPE_2D, .tiling = VK_IMAGE_TILING_OPTIMAL,
		.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT };
	VkExternalImageFormatProperties external_properties = { .sType = VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES };
	VkImageFormatProperties2 properties2 = { .sType = VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, .pNext = &external_properties };
	VkResult result = vkGetPhysicalDeviceImageFormatProperties2(gpu, &format, &properties2);
	VkExternalMemoryFeatureFlags features;

	if (result != VK_SUCCESS) {
		printf("dma-buf of an R8G8B8A8 image: no (VkResult %d)\n", (int)result);
		return;
	}
	features = external_properties.externalMemoryProperties.externalMemoryFeatures;
	printf("dma-buf of an R8G8B8A8 image (tiled, a colour attachment, sampled): %s%s%s\n",
		features & VK_EXTERNAL_MEMORY_FEATURE_EXPORTABLE_BIT ? "exportable" : "not exportable",
		features & VK_EXTERNAL_MEMORY_FEATURE_IMPORTABLE_BIT ? ", importable" : ", not importable",
		features & VK_EXTERNAL_MEMORY_FEATURE_DEDICATED_ONLY_BIT ? "; dedicated memory only" : "");
}


/* what the bench was asked for, for the child that runs it */
static double bench_seconds;
static uint32_t bench_width, bench_height;
static int bench_iterations;

static void run_bench(void)
{
	bench(bench_seconds, bench_width, bench_height, bench_iterations);
}

/* " word" appended for each bit that is set; names[i] names bit i */
static void flag_words(char *out, size_t size, uint32_t flags, const char *const *names, uint32_t count)
{
	size_t used = strlen(out);

	for (uint32_t i = 0; i < count; i++) {
		size_t n;

		if (!(flags & (1u << i)))
			continue;
		n = strlen(names[i]);
		if (used + n + 1 >= size)
			break;
		out[used++] = ' ';
		memcpy(out + used, names[i], n + 1);
		used += n;
	}
}

static void show_info(void)
{
	static const char *const queue_words[] = { "graphics", "compute", "transfer", "sparse", "protected" };
	static const char *const memory_words[] = { "device-local", "host-visible", "host-coherent", "host-cached", "lazily-allocated" };
	VkQueueFamilyProperties *families;
	VkExtent3D g;
	char text[64], line[128];
	uint32_t count = 0, v = VK_API_VERSION_1_0;
	PFN_vkEnumerateInstanceVersion enumerate_version =
		(PFN_vkEnumerateInstanceVersion)vkGetInstanceProcAddr(instance, "vkEnumerateInstanceVersion");

	if (enumerate_version)
		enumerate_version(&v);
	version(v, text);
	printf("Vulkan %s from the loader\n", text);
	version(properties.apiVersion, text);
	printf("Device: %s, %s; Vulkan %s; vendor 0x%04x, device 0x%04x\n", properties.deviceName, type_name(properties.deviceType),
		text, properties.vendorID, properties.deviceID);
	T(vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, NULL));
	families = calloc(count, sizeof *families);
	T(vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, families));
	printf("Queue families: %u\n", count);
	for (uint32_t i = 0; i < count; i++) {
		line[0] = '\0';
		flag_words(line, sizeof line, families[i].queueFlags, queue_words, 5);
		g = families[i].minImageTransferGranularity;
		printf("  %u:%s; %u queue%s; %u bits of a timestamp counter; images for transfer in %u x %u x %u%s\n", i, line,
			families[i].queueCount, families[i].queueCount == 1 ? "" : "s", families[i].timestampValidBits, g.width, g.height, g.depth,
			i == family ? "  <- used" : "");
	}
	free(families);
	printf("Memory: %u heap%s, %u type%s\n", memory.memoryHeapCount, memory.memoryHeapCount == 1 ? "" : "s",
		memory.memoryTypeCount, memory.memoryTypeCount == 1 ? "" : "s");
	for (uint32_t i = 0; i < memory.memoryHeapCount; i++)
		printf("  heap %u: %.2f GiB%s\n", i, (double)memory.memoryHeaps[i].size / 1073741824.0,
			memory.memoryHeaps[i].flags & VK_MEMORY_HEAP_DEVICE_LOCAL_BIT ? ", device-local" : "");
	for (uint32_t i = 0; i < memory.memoryTypeCount; i++) {
		line[0] = '\0';
		flag_words(line, sizeof line, memory.memoryTypes[i].propertyFlags, memory_words, 5);
		printf("  type %u: heap %u,%s\n", i, memory.memoryTypes[i].heapIndex, line);
	}
	printf("Limits: images up to %u x %u; colour attachments with samples", properties.limits.maxImageDimension2D,
		properties.limits.maxImageDimension2D);
	for (int i = 0; i < 6; i++)
		if (properties.limits.framebufferColorSampleCounts & (1u << i))
			printf(" %u", 1u << i);
	printf(";\n  compute: up to %u x %u x %u groups of %u x %u x %u threads, %u KiB of shared memory;\n",
		properties.limits.maxComputeWorkGroupCount[0], properties.limits.maxComputeWorkGroupCount[1],
		properties.limits.maxComputeWorkGroupCount[2], properties.limits.maxComputeWorkGroupSize[0],
		properties.limits.maxComputeWorkGroupSize[1], properties.limits.maxComputeWorkGroupSize[2],
		properties.limits.maxComputeSharedMemorySize / 1024);
	printf("  push constants up to %u bytes; a timestamp tick of %.1f ns; a buffer and an image in one allocation %lu bytes apart at least\n",
		properties.limits.maxPushConstantsSize, (double)properties.limits.timestampPeriod,
		(unsigned long)properties.limits.bufferImageGranularity);
	show_formats();
	show_extensions();
	show_dma_buf_images();
}

static void usage(void) __attribute__((noreturn));

static void usage(void)
{
	fprintf(stderr, "usage: diting-vulkan-test [--gpu N] [check [name...]] | info | "
		"bench [seconds >= 0] [width, height: 64 to 8192] [iterations: 10, 100, 1000 or 10000]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *args[16];
	int nargs = 0, index = 0, iterations = 1000, wanted, run, found, k;
	long width = 1280, height = 720;
	double seconds = 10.0;

	trace = getenv("VULKAN_TEST_TRACE") != NULL;
	if (argc == 2 && (!strcmp(argv[1], "-h") || !strcmp(argv[1], "--help"))) {
		fputs(help, stdout);
		return 0;
	}
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--gpu")) {
			if (++i >= argc)
				usage();
			index = atoi(argv[i]);
		} else if (nargs < (int)(sizeof args / sizeof args[0])) {
			args[nargs++] = argv[i];
		} else {
			usage();
		}
	}
	if (index < 0)
		usage();
	wanted = nargs > 1 && !strcmp(args[0], "check");
	for (int a = 1; wanted && a < nargs; a++) {
		found = 0;
		for (size_t i = 0; i < sizeof checks / sizeof checks[0]; i++)
			found |= !strcmp(args[a], checks[i].name);
		if (!found) {
			fprintf(stderr, "diting-vulkan-test: there is no check '%s'\n", args[a]);
			usage();
		}
	}
	if (nargs > 0 && !strcmp(args[0], "bench")) {
		seconds = nargs > 1 ? atof(args[1]) : 10.0;
		width = nargs > 2 ? atol(args[2]) : 1280;
		height = nargs > 3 ? atol(args[3]) : 720;
		iterations = nargs > 4 ? atoi(args[4]) : 1000;
		for (k = 0; k < 4 && loop_counts[k] != iterations; k++)
			;
		if (nargs > 5 || seconds < 0 || width < 64 || width > 8192 || height < 64 || height > 8192 || k == 4)
			usage();
	} else if (nargs > 1 || (nargs == 1 && strcmp(args[0], "check") && strcmp(args[0], "info"))) {
		usage();
	}
	vulkan_enumerate((uint32_t)index);

	/* the checks: all of them, or those named */
	if (nargs == 0 || !strcmp(args[0], "check")) {
		for (size_t i = 0; i < sizeof checks / sizeof checks[0]; i++) {
			run = !wanted;
			for (int a = 1; a < nargs; a++)
				run |= !strcmp(args[a], checks[i].name);
			if (run)
				run_isolated(checks[i].name, checks[i].run);
		}
		printf("%d checks: %d passed, %d failed, %d skipped\n", passed + failed + skipped, passed, failed, skipped);
		return failed ? 1 : 0;
	}
	if (!strcmp(args[0], "info")) {
		show_info();
		return 0;
	}
	bench_seconds = seconds;
	bench_width = (uint32_t)width;
	bench_height = (uint32_t)height;
	bench_iterations = iterations;
	run_isolated("bench", run_bench);
	return failed ? 1 : 0;
}
