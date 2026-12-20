package com.quickcommerce.inventory.kafka;

import com.quickcommerce.inventory.event.InventoryLowEvent;
import com.quickcommerce.inventory.event.InventoryOutEvent;
import com.quickcommerce.inventory.event.InventoryRestockEvent;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Component;

@Slf4j
@Component
@RequiredArgsConstructor
public class InventoryEventPublisher {

    private final KafkaTemplate<String, Object> kafkaTemplate;

    public void publishInventoryLow(InventoryLowEvent event) {
        kafkaTemplate.send(InventoryLowEvent.TOPIC, event.getProductId(), event);
        log.info("Published inventory.low event for productId={}, qty={}", event.getProductId(), event.getAvailableQty());
    }

    public void publishInventoryOut(InventoryOutEvent event) {
        kafkaTemplate.send(InventoryOutEvent.TOPIC, event.getProductId(), event);
        log.info("Published inventory.out event for productId={}", event.getProductId());
    }

    public void publishInventoryRestock(InventoryRestockEvent event) {
        kafkaTemplate.send(InventoryRestockEvent.TOPIC, event.getProductId(), event);
        log.info("Published inventory.restock event for productId={}, qty={}", event.getProductId(), event.getAvailableQty());
    }
}
