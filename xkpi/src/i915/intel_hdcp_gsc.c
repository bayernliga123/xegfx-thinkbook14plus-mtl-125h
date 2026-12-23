// SPDX-License-Identifier: MIT
/*
 * Copyright 2023, Intel Corporation.
 */

#include <linux/pci.h>
#include <drm/drm_cache.h>
#include "gt/uc/intel_gsc_fw.h"
#include "xg_hdcp.h"
#include <drm/intel/i915_hdcp_interface.h>

#include "gem/i915_gem_region.h"
#include "gt/intel_gt.h"
#include "gt/uc/intel_gsc_uc_heci_cmd_submit.h"
#include "i915_drv.h"
#include "i915_utils.h"
#include "display/intel_hdcp_gsc.h"
#include "display/intel_hdcp_gsc_message.h"

struct intel_hdcp_gsc_message {
	struct i915_vma *vma;
	void *hdcp_cmd_in;
	void *hdcp_cmd_out;
};

bool intel_hdcp_gsc_cs_required(struct intel_display *display)
{
	return DISPLAY_VER(display) >= 14;
}

bool intel_hdcp_gsc_check_status(struct intel_display *display)
{
	struct drm_i915_private *i915 = to_i915(display->drm);
	struct intel_gt *gt = i915->media_gt;
	struct intel_gsc_uc *gsc = gt ? &gt->uc.gsc : NULL;

	if (!gsc || !intel_uc_fw_is_running(&gsc->fw)) {
		drm_dbg_kms(display->drm,
			    "GSC components required for HDCP2.2 are not ready\n");
		return false;
	}

	return true;
}

/*This function helps allocate memory for the command that we will send to gsc cs */
static int intel_hdcp_gsc_initialize_message(struct drm_i915_private *i915,
					     struct intel_hdcp_gsc_message *hdcp_message)
{
	struct intel_gt *gt = i915->media_gt;
	struct drm_i915_gem_object *obj = NULL;
	struct i915_vma *vma = NULL;
	void *cmd_in, *cmd_out;
	int err;

	/* allocate object of two page for HDCP command memory and store it */
	obj = i915_gem_object_create_shmem(i915, 2 * PAGE_SIZE);

	if (IS_ERR(obj)) {
		drm_err(&i915->drm, "Failed to allocate HDCP streaming command!\n");
		return PTR_ERR(obj);
	}

	cmd_in = i915_gem_object_pin_map_unlocked(obj, intel_gt_coherent_map_type(gt, obj, true));
	if (IS_ERR(cmd_in)) {
		drm_err(&i915->drm, "Failed to map gsc message page!\n");
		err = PTR_ERR(cmd_in);
		goto out_unpin;
	}

	cmd_out = cmd_in + PAGE_SIZE;

	vma = i915_vma_instance(obj, &gt->ggtt->vm, NULL);
	if (IS_ERR(vma)) {
		err = PTR_ERR(vma);
		goto out_unmap;
	}

	err = i915_vma_pin(vma, 0, 0, PIN_GLOBAL | PIN_HIGH);
	if (err)
		goto out_unmap;

	memset(cmd_in, 0, obj->base.size);

	hdcp_message->hdcp_cmd_in = cmd_in;
	hdcp_message->hdcp_cmd_out = cmd_out;
	hdcp_message->vma = vma;

	return 0;

out_unmap:
	i915_gem_object_unpin_map(obj);
out_unpin:
	i915_gem_object_put(obj);
	return err;
}

static const struct i915_hdcp_ops gsc_hdcp_ops = {
	.initiate_hdcp2_session = intel_hdcp_gsc_initiate_session,
	.verify_receiver_cert_prepare_km =
				intel_hdcp_gsc_verify_receiver_cert_prepare_km,
	.verify_hprime = intel_hdcp_gsc_verify_hprime,
	.store_pairing_info = intel_hdcp_gsc_store_pairing_info,
	.initiate_locality_check = intel_hdcp_gsc_initiate_locality_check,
	.verify_lprime = intel_hdcp_gsc_verify_lprime,
	.get_session_key = intel_hdcp_gsc_get_session_key,
	.repeater_check_flow_prepare_ack =
				intel_hdcp_gsc_repeater_check_flow_prepare_ack,
	.verify_mprime = intel_hdcp_gsc_verify_mprime,
	.enable_hdcp_authentication = intel_hdcp_gsc_enable_authentication,
	.close_hdcp_session = intel_hdcp_gsc_close_session,
};

static int intel_hdcp_gsc_hdcp2_init(struct intel_display *display)
{
	struct drm_i915_private *i915 = to_i915(display->drm);
	struct intel_hdcp_gsc_message *hdcp_message;
	int ret;

	hdcp_message = kzalloc(sizeof(*hdcp_message), GFP_KERNEL);

	if (!hdcp_message)
		return -ENOMEM;

	/*
	 * NOTE: No need to lock the comp mutex here as it is already
	 * going to be taken before this function called
	 */
	display->hdcp.hdcp_message = hdcp_message;
	ret = intel_hdcp_gsc_initialize_message(i915, hdcp_message);

	if (ret)
		drm_err(display->drm, "Could not initialize hdcp_message\n");

	return ret;
}

static void intel_hdcp_gsc_free_message(struct intel_display *display)
{
	struct intel_hdcp_gsc_message *hdcp_message =
					display->hdcp.hdcp_message;

	hdcp_message->hdcp_cmd_in = NULL;
	hdcp_message->hdcp_cmd_out = NULL;
	i915_vma_unpin_and_release(&hdcp_message->vma, I915_VMA_RELEASE_MAP);
	kfree(hdcp_message);
}

int intel_hdcp_gsc_init(struct intel_display *display)
{
	struct i915_hdcp_arbiter *data;
	int ret;

	data = kzalloc(sizeof(struct i915_hdcp_arbiter), GFP_KERNEL);
	if (!data)
		return -ENOMEM;

	mutex_lock(&display->hdcp.hdcp_mutex);
	display->hdcp.arbiter = data;
	display->hdcp.arbiter->hdcp_dev = display->drm->dev;
	display->hdcp.arbiter->ops = &gsc_hdcp_ops;
	ret = intel_hdcp_gsc_hdcp2_init(display);
	mutex_unlock(&display->hdcp.hdcp_mutex);

	return ret;
}

void intel_hdcp_gsc_fini(struct intel_display *display)
{
	intel_hdcp_gsc_free_message(display);
	kfree(display->hdcp.arbiter);
}

static int intel_gsc_send_sync(struct drm_i915_private *i915,
			       struct intel_gsc_mtl_header *header_in,
			       struct intel_gsc_mtl_header *header_out,
			       u64 addr_in, u64 addr_out,
			       size_t msg_out_len)
{
	struct intel_gt *gt = i915->media_gt;
	int ret;

	const size_t out_total = msg_out_len + sizeof(*header_out);

	/* Wa_22016122933 applies to each pending-message resubmission. */
	header_out->validity_marker = 0;
	drm_clflush_virt_range(header_in, header_in->message_size);
	drm_clflush_virt_range(header_out, out_total);
	wmb();
	ret = intel_gsc_uc_heci_cmd_submit_packet(&gt->uc.gsc, addr_in,
						  header_in->message_size,
						  addr_out, out_total);
	drm_clflush_virt_range(header_out, out_total);
	mb();
	if (ret) {
		drm_err(&i915->drm, "failed to send gsc HDCP msg (%d)\n", ret);
		return ret;
	}

	/*
	 * Checking validity marker and header status to see if some error has
	 * blocked us from sending message to gsc cs
	 */
	if (header_out->validity_marker != GSC_HECI_VALIDITY_MARKER) {
		drm_err(&i915->drm, "invalid validity marker\n");
		return -EINVAL;
	}

	if (header_out->status != 0) {
		drm_err(&i915->drm, "header status indicates error %d\n",
			header_out->status);
		return -EINVAL;
	}

	if (header_out->flags & GSC_OUTFLAG_MSG_PENDING) {
		header_in->gsc_message_handle = header_out->gsc_message_handle;
		return -EAGAIN;
	}

	return 0;
}

static DEFINE_MUTEX(xg_hdcp_mutex);
static struct intel_hdcp_gsc_message xg_hdcp_msg;
static bool xg_hdcp_vma_busy;
static struct intel_gt *xg_hdcp_busy_gt;
extern int xg_kext_pm_is_suspended(void);

_Static_assert(sizeof(struct hdcp_cmd_header) == 16, "HDCP command header");
_Static_assert(sizeof(struct intel_gsc_mtl_header) + XG_HDCP_MAX_PAYLOAD == PAGE_SIZE,
	       "GSC packet size");

static int hdcp_gsc_send(struct drm_i915_private *i915,
			 struct intel_hdcp_gsc_message *hdcp_message,
			 const void *msg_in, size_t msg_in_len,
			 void *msg_out, size_t msg_out_len,
			 struct xg_hdcp_gsc_req *req)
{
	struct intel_gt *gt = i915->media_gt;
	struct intel_gsc_mtl_header *header_in, *header_out;
	const size_t max_msg_size = PAGE_SIZE - sizeof(*header_in);
	const struct hdcp_cmd_header *reply;
	u64 addr_in, addr_out, host_session_id;
	u32 reply_size, msg_size_in, msg_size_out;
	int ret, tries = 0;

	if (!intel_uc_uses_gsc_uc(&gt->uc))
		return -ENODEV;

	if (msg_in_len > max_msg_size || msg_out_len > max_msg_size)
		return -ENOSPC;

	msg_size_in = msg_in_len + sizeof(*header_in);
	/* Receive the full standalone reply even when the caller has less space. */
	msg_size_out = req ? PAGE_SIZE : msg_out_len + sizeof(*header_out);
	header_in = hdcp_message->hdcp_cmd_in;
	header_out = hdcp_message->hdcp_cmd_out;
	addr_in = i915_ggtt_offset(hdcp_message->vma);
	addr_out = addr_in + PAGE_SIZE;

	memset(header_in, 0, msg_size_in);
	memset(header_out, 0, msg_size_out);
	get_random_bytes(&host_session_id, sizeof(u64));
	intel_gsc_uc_heci_cmd_emit_mtl_header(header_in, HECI_MEADDRESS_HDCP,
					      msg_size_in, host_session_id);
	memcpy(hdcp_message->hdcp_cmd_in + sizeof(*header_in), msg_in, msg_in_len);

	/* Pending replies carry the handle for the next attempt. */
	do {
		if (req && xg_kext_pm_is_suspended())
			return -EAGAIN;
		ret = intel_gsc_send_sync(i915, header_in, header_out, addr_in,
					  addr_out, msg_size_out - sizeof(*header_out));
		if (ret != -EAGAIN)
			break;
		msleep(50);
	} while (++tries < 20);

	if (ret) {
		if (req && ret == -ETIME) {
			xg_hdcp_vma_busy = true;
			xg_hdcp_busy_gt = gt;
		}
		return ret;
	}

	if ((header_out->message_size & ~0xFFFFFu) ||
	    header_out->message_size < sizeof(*header_out) ||
	    header_out->message_size > PAGE_SIZE)
		return -EPROTO;

	reply_size = header_out->message_size - sizeof(*header_out);
	reply = (const void *)(header_out + 1);
	if (reply_size < sizeof(*reply))
		return -EPROTO;
	if (req)
		req->fw_status = reply->status;
	if (reply_size > msg_out_len)
		return -ENOSPC;
	if (!req && reply_size < msg_out_len && !reply->status)
		return -EPROTO;

	memcpy(msg_out, reply, reply_size);
	if (req) {
		req->out_len = reply_size;
		if (req->fw_status)
			return -EIO;
	}
	return 0;
}

ssize_t intel_hdcp_gsc_msg_send(struct drm_i915_private *i915, u8 *msg_in,
				size_t msg_in_len, u8 *msg_out,
				size_t msg_out_len)
{
	return hdcp_gsc_send(i915, i915->display.hdcp.hdcp_message,
			     msg_in, msg_in_len, msg_out, msg_out_len, NULL);
}

static int xg_hdcp_check_ready(struct drm_i915_private *i915)
{
	struct intel_gt *mgt = i915->media_gt;

	if (!mgt || !intel_uc_uses_gsc_uc(&mgt->uc))
		return -ENODEV;
	if (xg_kext_pm_is_suspended() || !intel_uc_fw_is_running(&mgt->uc.gsc.fw) ||
	    !intel_gsc_uc_fw_proxy_init_done(&mgt->uc.gsc, true))
		return -EAGAIN;
	return 0;
}

static int xg_hdcp_dispatch(struct drm_i915_private *i915, struct xg_hdcp_gsc_req *req)
{
	struct intel_gt *mgt = i915->media_gt;
	int err;

	err = xg_hdcp_check_ready(i915);
	if (err || req->cmd_id == XG_HDCP_CMD_STATUS_PROBE)
		return err;

	/* Refuse reusing the shared 2-page VMA while a timed-out GSC request is still active. */
	if (xg_hdcp_vma_busy) {
		if (!intel_gt_is_wedged(mgt) && intel_gt_wait_for_idle(mgt, 0) != 0)
			return -EBUSY;
		xg_hdcp_vma_busy = false;
		xg_hdcp_busy_gt = NULL;
	}

	if (!xg_hdcp_msg.vma) {
		err = intel_guc_allocate_and_map_vma(gt_to_guc(mgt), 2 * PAGE_SIZE,
						     &xg_hdcp_msg.vma, &xg_hdcp_msg.hdcp_cmd_in);
		if (err)
			return err;
		xg_hdcp_msg.hdcp_cmd_out = (char *)xg_hdcp_msg.hdcp_cmd_in + PAGE_SIZE;
	}
	return hdcp_gsc_send(i915, &xg_hdcp_msg, req->in_buf, req->in_len,
			     req->out_buf, req->out_cap, req);
}

int xg_hdcp_gsc_cmd(struct xg_hdcp_gsc_req *req)
{
	struct pci_dev *pdev = NULL;
	struct drm_i915_private *i915;
	const struct hdcp_cmd_header *cmd;
	intel_wakeref_t wakeref;
	int err = -ENODEV;
	bool probe;

	if (!req || req->abi_version != XG_HDCP_ABI_VERSION)
		return -EINVAL;
	req->out_len = req->fw_status = 0;
	if (req->cmd_id == XG_HDCP_CMD_VERIFY_REPEATER ||
	    req->cmd_id == XG_HDCP_CMD_REPEATER_STREAM_REQ)
		return req->status = -EOPNOTSUPP;
	probe = req->cmd_id == XG_HDCP_CMD_STATUS_PROBE;
	if (!probe) {
		cmd = req->in_buf;
		if (req->cmd_id < XG_HDCP_CMD_INITIATE_SESSION ||
		    req->cmd_id > XG_HDCP_CMD_CLOSE_SESSION ||
		    !cmd || !req->out_buf || req->in_len < sizeof(*cmd) ||
		    req->in_len > XG_HDCP_MAX_PAYLOAD || req->out_cap > XG_HDCP_MAX_PAYLOAD ||
		    cmd->api_version != XG_HDCP_API_VERSION || cmd->command_id != req->cmd_id ||
		    cmd->buffer_len != req->in_len - sizeof(*cmd))
			return req->status = -EINVAL;
		mutex_lock(&xg_hdcp_mutex);
	}

	while ((pdev = lkpi_pci_get_device(PCI_VENDOR_ID_INTEL, PCI_ANY_ID, pdev)) != NULL) {
		i915 = pdev_to_i915(pdev);
		if (!i915)
			continue;
		err = -EAGAIN;
		if (!xg_kext_pm_is_suspended()) {
			with_intel_runtime_pm(&i915->runtime_pm, wakeref)
				err = xg_hdcp_dispatch(i915, req);
		}
		pci_dev_put(pdev);
		break;
	}
	if (!probe)
		mutex_unlock(&xg_hdcp_mutex);
	return req->status = err;
}

int xg_hdcp_gsc_is_ready(void)
{
	struct xg_hdcp_gsc_req probe = {
		.abi_version = XG_HDCP_ABI_VERSION,
		.cmd_id = XG_HDCP_CMD_STATUS_PROBE,
	};

	return xg_hdcp_gsc_cmd(&probe) == 0;
}

int xg_hdcp_gsc_is_ready_if_awake(void)
{
	struct pci_dev *pdev = NULL;
	struct drm_i915_private *i915;
	intel_wakeref_t wakeref;
	int ready = 0;

	while ((pdev = lkpi_pci_get_device(PCI_VENDOR_ID_INTEL, PCI_ANY_ID, pdev)) != NULL) {
		i915 = pdev_to_i915(pdev);
		if (!i915)
			continue;
		if (!xg_kext_pm_is_suspended()) {
			with_intel_runtime_pm_if_in_use(&i915->runtime_pm, wakeref)
				ready = xg_hdcp_check_ready(i915) == 0;
		}
		pci_dev_put(pdev);
		break;
	}
	return ready;
}

void xg_hdcp_gsc_fini(void)
{
	mutex_lock(&xg_hdcp_mutex);
	if (xg_hdcp_vma_busy && xg_hdcp_busy_gt) {
		if (!intel_gt_is_wedged(xg_hdcp_busy_gt) &&
		    intel_gt_wait_for_idle(xg_hdcp_busy_gt, msecs_to_jiffies(1000)) != 0) {
			mutex_unlock(&xg_hdcp_mutex);
			return;
		}
		xg_hdcp_vma_busy = false;
		xg_hdcp_busy_gt = NULL;
	}
	if (xg_hdcp_msg.vma)
		i915_vma_unpin_and_release(&xg_hdcp_msg.vma, I915_VMA_RELEASE_MAP);
	memset(&xg_hdcp_msg, 0, sizeof(xg_hdcp_msg));
	mutex_unlock(&xg_hdcp_mutex);
}
