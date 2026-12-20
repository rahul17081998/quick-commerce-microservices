package com.quickcommerce.delivery.controller;

import com.quickcommerce.common.dto.ApiResponse;
import com.quickcommerce.delivery.dto.response.DeliveryTaskResponse;
import com.quickcommerce.delivery.service.DeliveryTaskService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/delivery/track")
@RequiredArgsConstructor
public class TrackingController {

    private final DeliveryTaskService taskService;

    @GetMapping("/{orderId}")
    public ResponseEntity<ApiResponse<DeliveryTaskResponse>> trackOrder(
            @PathVariable String orderId) {
        return ResponseEntity.ok(ApiResponse.ok("Tracking info fetched", taskService.trackByOrderId(orderId)));
    }
}
