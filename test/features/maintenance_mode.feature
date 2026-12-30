@database @conn @maintenance_mode
Feature: Maintenance mode
  While huddlz is down for maintenance, visitors learn it is coming back.

  Scenario: Someone opens huddlz during maintenance
    Given huddlz is down for maintenance
    When a visitor opens the discover page address
    Then they are told huddlz will be right back
    And search engines are told the page is only temporarily unavailable
    And the server still counts as healthy, so visitors keep reaching the page

  Scenario: Maintenance ends
    Given huddlz is back from maintenance
    When a visitor opens the discover page address
    Then they see huddlz as usual
