= Note

- How the made\-up bakery orders flour.
  - ```mermaid
    flowchart TD
      A[Check the shelf] --> B{Enough flour?}
      B -->|no| C["Order #flour [[bulk]]"]
      B -->|yes| D(Bake for $5)
      C --> D
    ```
